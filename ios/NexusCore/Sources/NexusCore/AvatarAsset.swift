import Foundation
#if canImport(Darwin)
import Darwin
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

enum AvatarAssetError: LocalizedError {
    case fileType, tooLarge, badEncoding, invalidLine(Int), unsupportedLine(Int), limit, empty, badGeometry, storageFull
    var errorDescription:String? {
        switch self {
        case .fileType:return "请选择普通 .obj 文件；不接收目录、链接或网页地址。"
        case .tooLarge:return "模型文件上限 512 KiB。请先在建模工具中精简网格。"
        case .badEncoding:return "模型必须是 UTF-8 文本 OBJ。"
        case .invalidLine(let line):return "OBJ 第 \(line) 行坐标/索引不合法。"
        case .unsupportedLine(let line):return "OBJ 第 \(line) 行包含未支持内容；仅支持纯几何 v/vt/vn/f 和对象分组。请关闭外部材质、纹理和动画导出。"
        case .limit:return "模型过大：最多 12,000 个顶点、24,000 个三角面。"
        case .empty:return "模型没有有效顶点或面。"
        case .badGeometry:return "模型存在退化三角面、孤立顶点或无法确定的法向。请清理网格后导入。"
        case .storageFull:return "本机角色资产已达 64 个，请使用已导入搭配。"
        }
    }
}

/// A data-only OBJ reader. It never invokes SceneKit asset loaders, opens
/// material/texture paths, resolves references, creates scripts, or uses the importer
/// filename as a storage path. Imported geometry is rendered using our own material.
enum AvatarAssetParser {
    static let maxBytes=512*1024, maxVertices=12_000, maxTriangles=24_000
    static func parse(_ data:Data) throws -> AvatarGeometry.Mesh {
        guard !data.isEmpty,data.count<=maxBytes else {throw AvatarAssetError.tooLarge}
        guard !data.contains(0),let text=String(data:data,encoding:.utf8) else {throw AvatarAssetError.badEncoding}
        var vertices=[AvatarGeometry.V](),indices=[Int32]()
        var texCount=0,normalCount=0
        let lines=text.split(omittingEmptySubsequences:false,whereSeparator:{$0.isNewline})
        guard lines.count<=45_000 else {throw AvatarAssetError.limit}
        for (offset,raw) in lines.enumerated() {
            let n=offset+1
            guard raw.utf8.count<=512 else {throw AvatarAssetError.invalidLine(n)}
            let before=raw.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false).first ?? ""
            let fields=before.split(whereSeparator:{$0.isWhitespace}).map(String.init)
            guard let op=fields.first else {continue}
            func number(_ value:String) throws -> Float {
                guard let v=Float(value),v.isFinite,abs(v)<=100_000 else {throw AvatarAssetError.invalidLine(n)}
                return v
            }
            switch op {
            case "v":
                guard fields.count==4 else {throw AvatarAssetError.invalidLine(n)}
                guard vertices.count<maxVertices else {throw AvatarAssetError.limit}
                vertices.append(AvatarGeometry.V(x:try number(fields[1]),y:try number(fields[2]),z:try number(fields[3])))
            case "vt":
                guard fields.count==3 || fields.count==4 else {throw AvatarAssetError.invalidLine(n)}
                guard texCount<maxVertices else {throw AvatarAssetError.limit}
                for value in fields.dropFirst(){_=try number(value)}
                texCount+=1
            case "vn":
                guard fields.count==4 else {throw AvatarAssetError.invalidLine(n)}
                guard normalCount<maxVertices else {throw AvatarAssetError.limit}
                for value in fields.dropFirst(){_=try number(value)}
                normalCount+=1
            case "o","g","s":
                // Metadata is discarded, never interpreted as a filename or command.
                guard fields.dropFirst().allSatisfy({ !$0.contains("/") && !$0.contains("\\") && !$0.contains(":") && $0 != ".." }) else {throw AvatarAssetError.unsupportedLine(n)}
            case "f":
                guard fields.count==4 || fields.count==5 else {throw AvatarAssetError.invalidLine(n)}
                guard indices.count/3+(fields.count-3)<=maxTriangles else {throw AvatarAssetError.limit}
                let face=try fields.dropFirst().map{ token -> Int32 in
                    let parts=token.split(separator:"/",omittingEmptySubsequences:false)
                    guard (1...3).contains(parts.count),let vertex=Int(parts[0]),vertex>0,vertex<=vertices.count else {throw AvatarAssetError.invalidLine(n)}
                    if parts.count>=2 && !parts[1].isEmpty {
                        guard let uv=Int(parts[1]),uv>0,uv<=texCount else {throw AvatarAssetError.invalidLine(n)}
                    } else if parts.count==2 {throw AvatarAssetError.invalidLine(n)}
                    if parts.count==3 {
                        guard let normal=Int(parts[2]),normal>0,normal<=normalCount else {throw AvatarAssetError.invalidLine(n)}
                    }
                    return Int32(vertex-1)
                }
                guard Set(face).count==face.count else {throw AvatarAssetError.badGeometry}
                for i in 1..<(face.count-1){indices += [face[0],face[i],face[i+1]]}
            default: throw AvatarAssetError.unsupportedLine(n)
            }
        }
        guard vertices.count>=3,!indices.isEmpty else {throw AvatarAssetError.empty}
        // Center and scale into a known thumbnail volume without trusting source units.
        // An explicit compact-use rule prevents orphan vertices from distorting bounds.
        guard Set(indices).count==vertices.count else {throw AvatarAssetError.badGeometry}
        let xs=vertices.map(\.x),ys=vertices.map(\.y),zs=vertices.map(\.z)
        guard let x0=xs.min(),let x1=xs.max(),let y0=ys.min(),let y1=ys.max(),let z0=zs.min(),let z1=zs.max() else {throw AvatarAssetError.empty}
        let span=max(x1-x0,max(y1-y0,z1-z0))
        guard span.isFinite,span>0.00001 else {throw AvatarAssetError.badGeometry}
        let scale:Float=1.72/span,cx=(x0+x1)/2,cy=(y0+y1)/2,cz=(z0+z1)/2
        vertices=vertices.map{AvatarGeometry.V(x:($0.x-cx)*scale,y:($0.y-cy)*scale,z:($0.z-cz)*scale)}
        var normals=Array(repeating:AvatarGeometry.V(x:0,y:0,z:0),count:vertices.count)
        for i in stride(from:0,to:indices.count,by:3) {
            let a=Int(indices[i]),b=Int(indices[i+1]),c=Int(indices[i+2])
            let n=(vertices[b]-vertices[a]).cross(vertices[c]-vertices[a])
            guard n.magnitude>0.0000001 else {throw AvatarAssetError.badGeometry}
            normals[a]=normals[a]+n;normals[b]=normals[b]+n;normals[c]=normals[c]+n
        }
        guard normals.allSatisfy({$0.magnitude>0.0000001}) else {throw AvatarAssetError.badGeometry}
        return AvatarGeometry.Mesh(vertices:vertices,indices:indices,normals:normals.map{$0.unit})
    }
}

struct AvatarAssetDescriptor: Codable, Equatable {
    let format:String
    let sha256:String?
    let bytes:Int
    let vertices:Int
    let triangles:Int
}

enum AvatarAssetStore {
    static func root() throws -> URL {
        try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
            .appendingPathComponent("NexusAvatarAssets",isDirectory:true)
    }
    private static func storedURL(_ id:String) -> URL? {
        guard let object=UUID(uuidString:id),let directory=try? Self.root(),
              let values=try? directory.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]),
              values.isDirectory==true,values.isSymbolicLink != true else {return nil}
        return directory.appendingPathComponent(object.uuidString+".obj",isDirectory:false)
    }
    static func readBounded(_ url:URL,fileExtension expected:String="obj",limit:Int=AvatarAssetParser.maxBytes) throws -> Data {
        guard url.isFileURL,url.pathExtension.lowercased()==expected else {throw AvatarAssetError.fileType}
        let values=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard values.isRegularFile==true,values.isSymbolicLink != true else {throw AvatarAssetError.fileType}
        if let size=values.fileSize,size>limit {throw AvatarAssetError.tooLarge}
        #if canImport(Darwin)
        // Open the selected path without following a final symbolic link, then
        // verify the descriptor itself to close the stat/open race.
        let fd=url.withUnsafeFileSystemRepresentation { ptr -> Int32 in
            guard let ptr else {return -1}
            return Darwin.open(ptr,O_RDONLY|O_NOFOLLOW|O_CLOEXEC)
        }
        guard fd>=0 else {throw AvatarAssetError.fileType}
        var info=stat()
        guard fstat(fd,&info)==0,(info.st_mode & mode_t(S_IFMT))==mode_t(S_IFREG) else {
            Darwin.close(fd);throw AvatarAssetError.fileType
        }
        guard info.st_size<=off_t(limit) else {
            Darwin.close(fd);throw AvatarAssetError.tooLarge
        }
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        #else
        let handle=try FileHandle(forReadingFrom:url)
        #endif
        defer {try? handle.close()}
        var data=Data()
        while data.count<=limit {
            guard let chunk=try handle.read(upToCount:min(64*1024,limit+1-data.count)),!chunk.isEmpty else {break}
            data.append(chunk)
        }
        guard !data.isEmpty,data.count<=limit else {throw AvatarAssetError.tooLarge}
        return data
    }
    static func ingest(_ url:URL) throws -> String {
        #if os(iOS) || os(macOS)
        let access=url.startAccessingSecurityScopedResource()
        defer {if access {url.stopAccessingSecurityScopedResource()}}
        #endif
        let data=try readBounded(url)
        return try ingestData(data)
    }
    static func ingestData(_ data:Data) throws -> String {
        _=try AvatarAssetParser.parse(data) // validate before any persistent copy
        let base=try root()
        try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
        let values=try base.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard values.isDirectory==true,values.isSymbolicLink != true else {throw AvatarAssetError.fileType}
        let count=(try? FileManager.default.contentsOfDirectory(at:base,includingPropertiesForKeys:nil).filter{
            $0.pathExtension=="obj" && UUID(uuidString:$0.deletingPathExtension().lastPathComponent) != nil
        }.count) ?? 0
        guard count<64 else {throw AvatarAssetError.storageFull}
        let id=UUID().uuidString
        let dest=base.appendingPathComponent(id+".obj",isDirectory:false)
        let staging=base.appendingPathComponent(".pending-"+id)
        do {
            try data.write(to:staging,options:.atomic)
            try FileManager.default.moveItem(at:staging,to:dest)
        }catch {try? FileManager.default.removeItem(at:staging);throw error}
        return id
    }
    static func exportData(_ id:String) throws -> Data {
        guard let url=storedURL(id) else {throw AvatarAssetError.fileType}
        let data=try readBounded(url);_=try AvatarAssetParser.parse(data);return data
    }
    static func load(_ id:String) -> AvatarGeometry.Mesh? {
        guard let url=storedURL(id),let data=try? readBounded(url) else {return nil}
        return try? AvatarAssetParser.parse(data)
    }
    static func descriptor(_ id:String) -> AvatarAssetDescriptor? {
        guard let url=storedURL(id),let data=try? readBounded(url),let mesh=try? AvatarAssetParser.parse(data) else {return nil}
        #if canImport(CryptoKit)
        let digest=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        #else
        let digest:String?=nil
        #endif
        return AvatarAssetDescriptor(format:"obj-geometry-v1",sha256:digest,bytes:data.count,vertices:mesh.vertices.count,triangles:mesh.indices.count/3)
    }
    /// Only used for assets freshly imported by the current unsaved studio draft.
    static func removeDraftAsset(_ id:String) {
        guard let url=storedURL(id),let values=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
              values.isRegularFile==true,values.isSymbolicLink != true else {return}
        try? FileManager.default.removeItem(at:url)
    }
}
