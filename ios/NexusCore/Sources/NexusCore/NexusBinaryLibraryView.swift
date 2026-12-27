import Foundation
import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

struct NexusBinaryLibraryView:View {
    @ObservedObject var model:AppModel
    var projectScope:String?
    @State private var items:[FileRow]=[]
    @State private var query=""
    @State private var busy=false
    @State private var error:String?
    @State private var picker=false
    @State private var pending:Upload?
    @State private var removing:FileRow?
    @State private var download:Downloaded?
    @State private var tempDirectory:URL?
    @State private var retry:Upload?
    private var origin:String{SharedScope.fence(model,nonce:"file-library")}
    struct FileRow:Decodable,Identifiable {
        let id:String,name:String,mime:String,sha256:String
        let project_id:String?
        let size:Int,created_at:Int,updated_at:Int,revision:Int
    }
    struct Directory:Decodable{let items:[FileRow]}
    struct Upload:Identifiable{let id:String;let name:String;let data:Data;let mime:String;let origin:String;let revision:Int;let project:String?}
    struct Downloaded:Identifiable{let id=UUID();let url:URL;let name:String}
    var body:some View {
        List{
            Section{
                Button {picker=true}label:{Label("上传文件",systemImage:"square.and.arrow.up")}.disabled(busy || origin.isEmpty)
                if busy{ProgressView("同步中")}
                if let error{Text(error).font(.caption).foregroundStyle(.red)}
                if let retry{Button("重试上传"){pending=retry}.disabled(busy)}
            }
            Section("服务器文件"){
                ForEach(items.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)}){row in
                    Button{Task{await fetch(row)}}label:{
                        HStack{
                            Image(systemName:row.mime.hasPrefix("image/") ? "photo":row.mime=="application/pdf" ? "doc.richtext":"doc")
                                .font(.title2).frame(width:32).foregroundStyle(Color.accentColor)
                            VStack(alignment:.leading){
                                Text(row.name).font(.headline)
                                Text(ByteCountFormatter.string(fromByteCount:Int64(row.size),countStyle:.file)+" · "+Date(timeIntervalSince1970:Double(row.updated_at)/1000).formatted(date:.numeric,time:.omitted)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.contextMenu{
                        Button("下载"){Task{await fetch(row)}}
                        Button("删除",role:.destructive){removing=row}
                        NavigationLink("历史版本"){NexusBinaryHistory(model:model,file:row)}
                    }
                }
                if items.isEmpty && !busy{Text("暂无文件").foregroundStyle(.secondary)}
            }
        }.navigationTitle("共享文件").searchable(text:$query,prompt:"搜索文件名")
        .task(id:origin){items=[];pending=nil;retry=nil;removing=nil;deleteTemporary();await refresh()}
        .refreshable{await refresh()}
        .fileImporter(isPresented:$picker,allowedContentTypes:[.data],allowsMultipleSelection:false){result in
            do{
                guard let url=try result.get().first else{return}
                let allowed=url.startAccessingSecurityScopedResource()
                defer {if allowed{url.stopAccessingSecurityScopedResource()}}
                let attributes=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentTypeKey])
                guard attributes.isRegularFile==true,attributes.isSymbolicLink != true,let size=attributes.fileSize,size>0,size<=5*1024*1024 else{throw URLError(.dataLengthExceedsMaximum)}
                let data=try Data(contentsOf:url,options:.mappedIfSafe)
                guard data.count<=5*1024*1024 else{throw URLError(.dataLengthExceedsMaximum)}
                pending=Upload(id:UUID().uuidString.lowercased(),name:String(url.lastPathComponent.prefix(160)),data:data,mime:attributes.contentType?.preferredMIMEType ?? "application/octet-stream",origin:origin,revision:0,project:projectScope)
            }catch{self.error="无法读取文件，单个文件上限 5 MiB。"}
        }
        .confirmationDialog("上传到服务器资料空间？",isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}}),presenting:pending){item in
            Button("上传"){pending=nil;Task{await upload(item)}}
            Button("取消",role:.cancel){}
        }message:{item in Text(item.name+" 将同步到当前服务器，不自动发送给模型。")}
        .confirmationDialog("删除共享文件？",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),presenting:removing){row in
            Button("删除",role:.destructive){removing=nil;Task{await delete(row)}}
            Button("取消",role:.cancel){}
        }message:{_ in Text("其他设备也会同步删除，历史版本可追溯。")}
        .sheet(item:$download,onDismiss:{deleteTemporary()}){value in
            NavigationStack{
                VStack(spacing:16){
                    Image(systemName:"doc.fill").font(.system(size:52)).foregroundStyle(Color.accentColor)
                    Text(value.name).font(.headline)
                    ShareLink(item:value.url){Label("打开或存储文件",systemImage:"square.and.arrow.up")}
                }.padding().navigationTitle("下载已验证")
            }
        }
    }
    private func deleteTemporary(){if let tempDirectory{try? FileManager.default.removeItem(at:tempDirectory)};tempDirectory=nil;download=nil}
    @MainActor private func refresh() async{
        let fence=origin;guard !fence.isEmpty else{return}
        busy=true;error=nil;defer{if fence==origin{busy=false}}
        do{let path="api/nexus/library-files"+(projectScope.map{"?project_id="+nexusQueryEncode($0)} ?? "");let value=try await model.client.decode(Directory.self,path:path);if fence==origin{items=value.items}}
        catch{if fence==origin{self.error="服务器文件读取失败。"}}
    }
    @MainActor private func upload(_ item:Upload) async{
        guard item.origin==origin,!origin.isEmpty else{return}
        busy=true;defer{if origin==item.origin{busy=false}}
        do{
            var payload:[String:Any]=["id":item.id,"name":item.name,"mime":item.mime,"data":item.data.base64EncodedString(),"expected_revision":item.revision]
            if let project=item.project{payload["project_id"]=project}
            _=try await model.client.decode(FileRow.self,path:"api/nexus/library-files",method:"PUT",body:try JSONSerialization.data(withJSONObject:payload))
            guard origin==item.origin else{return}
            retry=nil;await refresh()
        }catch{if origin==item.origin{self.error=error.localizedDescription;retry=item}}
    }
    @MainActor private func delete(_ row:FileRow) async{
        let fence=origin;guard !fence.isEmpty else{return}
        do{_=try await model.client.raw("api/nexus/library-files/"+row.id+"?expected_revision="+String(row.revision),method:"DELETE");if fence==origin{await refresh()}}
        catch{if fence==origin{self.error=error.localizedDescription}}
    }
    @MainActor private func fetch(_ row:FileRow) async {
        let fence=origin;guard !fence.isEmpty else{return}
        do{
            let (data,_)=try await model.client.raw("api/nexus/library-files/"+row.id+"/download?revision="+String(row.revision))
            guard fence==origin,data.count==row.size,
                  SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==row.sha256,
                  row.name==URL(fileURLWithPath:row.name).lastPathComponent,row.name != ".",row.name != ".." else{throw URLError(.cannotDecodeContentData)}
            deleteTemporary()
            let directory=FileManager.default.temporaryDirectory.appendingPathComponent("NexusFile-"+UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            tempDirectory=directory
            let url=directory.appendingPathComponent(row.name)
            #if os(iOS)
            try data.write(to:url,options:[.atomic,.completeFileProtection])
            #else
            try data.write(to:url,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
            #endif
            download=Downloaded(url:url,name:row.name)
        }catch{if fence==origin{self.error="文件下载或完整性校验失败。"}}
    }
}
private struct NexusBinaryHistory:View{
    @ObservedObject var model:AppModel
    let file:NexusBinaryLibraryView.FileRow
    @State private var rows:[NexusBinaryLibraryView.FileRow]=[]
    @State private var failure:String?
    @State private var output:URL?
    var body:some View{
        List{
            if let failure{Text(failure).foregroundStyle(.red)}
            ForEach(rows,id:\.revision){row in
                Button("版本 "+String(row.revision)+" · "+row.name){Task{await save(row)}}
            }
            if let output{ShareLink(item:output){Label("打开或存储已下载版本",systemImage:"square.and.arrow.up")}}
        }.navigationTitle("文件历史版本").task{
            let fence=SharedScope.fence(model,nonce:"binary-history")
            do{let result=try await model.client.decode(NexusBinaryLibraryView.Directory.self,path:"api/nexus/library-files/"+file.id+"/history");if fence==SharedScope.fence(model,nonce:"binary-history"){rows=result.items}}
            catch{failure="历史版本暂不可读取。"}
        }.onDisappear{clear()}
    }
    private func clear(){if let output{try? FileManager.default.removeItem(at:output.deletingLastPathComponent())};output=nil}
    @MainActor private func save(_ row:NexusBinaryLibraryView.FileRow) async{
        let fence=SharedScope.fence(model,nonce:"binary-history")
        guard !fence.isEmpty else{return}
        do{
            let (data,_)=try await model.client.raw("api/nexus/library-files/"+row.id+"/download?revision="+String(row.revision))
            guard fence==SharedScope.fence(model,nonce:"binary-history"),data.count==row.size,
                  SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==row.sha256,
                  row.name==URL(fileURLWithPath:row.name).lastPathComponent,row.name != ".",row.name != ".." else{throw URLError(.cannotDecodeContentData)}
            clear()
            let directory=FileManager.default.temporaryDirectory.appendingPathComponent("NexusFileHistory-"+UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let url=directory.appendingPathComponent(row.name)
            #if os(iOS)
            try data.write(to:url,options:[.atomic,.completeFileProtection])
            #else
            try data.write(to:url,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
            #endif
            output=url
        }catch{failure="下载历史版本失败。"}
    }
}
