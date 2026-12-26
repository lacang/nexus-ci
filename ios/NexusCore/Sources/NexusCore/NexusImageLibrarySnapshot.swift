import Foundation

/// Snapshot filesystem metadata once per refresh, never iterate or decode history
/// inside a scrolling SwiftUI body. Only immutable Sendable metadata crosses threads.
struct NexusImageLibrarySnapshot:Sendable {
    struct GIF:Identifiable,Sendable {
        let url:URL
        let date:Date?
        var id:URL{url}
    }
    let history:[NexusGeneratedImage]
    let gifs:[GIF]
    let legacyIDs:[String]
    static func legacyURL(_ id:String)->URL {
        let directory=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!
            .appendingPathComponent("NexusGeneratedImages",isDirectory:true)
        return directory.appendingPathComponent(id+".png")
    }
    static func loadHistory() async->[NexusGeneratedImage] {
        await Task.detached(priority:.userInitiated){NexusImageHistory.list()}.value
    }
    static func load(legacyIDs:[String])async->Self {
        await Task.detached(priority:.userInitiated){
            let root=Self.legacyURL("free").deletingLastPathComponent()
            let attrs=try? root.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
            let legacy=(attrs?.isDirectory==true && attrs?.isSymbolicLink != true) ? legacyIDs.filter{ id in
                guard id=="free" || NexusAtlasCell(id) != nil,
                      let v=try? Self.legacyURL(id).resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
                      v.isRegularFile==true,v.isSymbolicLink != true,let count=v.fileSize else{return false}
                return (1...24*1024*1024).contains(count)
            }:[]
            let gifs=NexusImageGIF.list().map{GIF(url:$0,date:(try? $0.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate)}
            return Self(history:NexusImageHistory.list(),gifs:gifs,legacyIDs:legacy)
        }.value
    }
}
