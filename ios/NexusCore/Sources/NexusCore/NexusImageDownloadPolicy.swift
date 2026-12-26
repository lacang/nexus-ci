import Foundation

/// Provider output URLs are not new service configuration or permission to use
/// ambient credentials. A configured same-origin private gateway is supported;
/// a response cannot name arbitrary local addresses on another origin.
enum NexusImageDownloadPolicy {
    static func allowed(_ raw:String,source:URL?)->URL? {
        guard (1...8192).contains(raw.utf8.count),let url=URL(string:raw),url.scheme?.lowercased()=="https",
              let host=url.host?.lowercased(),!host.isEmpty,url.user==nil,url.password==nil,url.fragment==nil else{return nil}
        if let source,source.scheme?.lowercased()=="https",source.host?.lowercased()==host,(source.port ?? 443)==(url.port ?? 443) {return url}
        guard (url.port ?? 443)==443 else{return nil}
        let normalized=host.hasSuffix(".") ? String(host.dropLast()):host
        let labels=normalized.split(separator:".",omittingEmptySubsequences:false)
        let reserved:Set<String>=["local","localhost","internal","home","lan","test","invalid","example","onion","arpa"]
        guard labels.count>=2,normalized.utf8.count<=253,
              let tail=labels.last,!reserved.contains(String(tail)),tail.utf8.first.map({(97...122).contains($0)})==true,
              labels.allSatisfy({part in
                  (1...63).contains(part.utf8.count) && part.first != "-" && part.last != "-" &&
                  part.utf8.allSatisfy{(97...122).contains($0)||(48...57).contains($0)||$0==45}
              }) else{return nil}
        return url
    }
}
