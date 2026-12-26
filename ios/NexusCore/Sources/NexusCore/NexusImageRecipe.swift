import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum NexusRecentImages {
    private static func valid(_ s:String)->Bool {
        guard let cell=NexusAtlasCell(s) else{return false}
        return cell.sheet>=0
    }
    static func ordered(saved:String,history:[String]=[])->[String] {
        var seen=Set<String>(),out=[String]()
        for id in saved.split(separator:",").map(String.init)+history where valid(id) {
            if seen.insert(id).inserted {out.append(id)}
            if out.count==30 {break}
        }
        return out
    }
    static func record(_ id:String,saved:String)->String {
        guard valid(id) else{return saved}
        return ordered(saved:id+","+saved).joined(separator:",")
    }
}

/// Portable allowlisted data only. Does not contain provider host, account ID, token,
/// job ID, reference-image contents, or paths. Prompts are included only by explicit export.
struct NexusImageRecipe:Encodable {
    let schema:Int=1
    let templateID:String,templateName:String,subject:String,prompt:String,model:String
    let options:NexusImageOptions
    let edit:Bool
    let sourceReferenceCount:Int?
    let hadMask:Bool?
    let expansionDirection:String?
    let expansionSize:String?
    init(_ r:NexusGeneratedImage) {
        templateID=r.templateID;templateName=r.templateName;subject=r.subject;prompt=r.prompt;model=r.modelName
        options=r.options.normalized;edit=r.isEdit;sourceReferenceCount=r.sentReferenceCount;hadMask=r.sentMask
        expansionDirection=r.canvasPlacement;expansionSize=r.canvasSize
    }
    func data() throws -> Data {let e=JSONEncoder();e.outputFormatting=[.sortedKeys,.prettyPrinted,.withoutEscapingSlashes];return try e.encode(self)}
}
private struct NexusRecipeFile:FileDocument {
    static let readableContentTypes=[UTType.json]
    let bytes:Data
    init(_ bytes:Data){self.bytes=bytes}
    init(configuration:ReadConfiguration)throws {
        guard let bytes=configuration.file.regularFileContents,bytes.count<=128*1024 else{throw CocoaError(.fileReadCorruptFile)}
        self.bytes=bytes
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper {FileWrapper(regularFileWithContents:bytes)}
}
struct NexusImageRecipePanel:View {
    let record:NexusGeneratedImage,currentModel:String
    @State private var confirm=false
    @State private var exporting=false
    @State private var document:NexusRecipeFile?
    @State private var notice:String?
    private var recipeContent:some View {
        DisclosureGroup("本次实际生成参数") {
            VStack(alignment:.leading,spacing:5){
                Text("原模型："+record.modelName).font(.caption)
                Text("尺寸：\(record.options.size) · 质量：\(record.options.quality) · 数量：\(record.options.count)").font(.caption)
                if record.modelName != currentModel {Text("当前模型不同 ("+currentModel+")，再次生成不会复用原服务商。").font(.caption).foregroundStyle(.orange)}
                if record.isEdit {
                    Text("原任务为图像编辑；参考图与遮罩未归档，再次生成需要重新选择。").font(.caption).foregroundStyle(.orange)
                    if let count=record.sentReferenceCount { let suffix = record.sentMask == true ? "，含遮罩" : ""; Text("原提交 \(count) 张参考图\(suffix)").font(.caption) }
                }
                Button("导出参数 JSON"){confirm=true}.font(.caption)
                if let notice{Text(notice).font(.caption).foregroundStyle(.secondary)}
            }
        }
    }
    var body:some View {
        recipeContent
        .confirmationDialog("导出本次实际参数？",isPresented:$confirm,titleVisibility:.visible){
            Button("导出"){
                do{document=NexusRecipeFile(try NexusImageRecipe(record).data());exporting=true}
                catch{notice="无法生成参数文件。"}
            }
        }message:{Text("参数包含你的原始描述与提示词；不会包含提供商地址、API Key、原参考图、遮罩文件、运行任务号。")}
        .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"Nexus-image-"+record.id.uuidString){ (result:Result<URL,Error>) in
            switch result {case .success:notice="参数已导出。";case .failure:notice="参数未导出。"}
        }
    }
}
