import Foundation

/// User-declared static restrictions. Unknown providers keep the existing UI.
struct NexusImageFeatureLimits:Codable,Equatable {
    let sizes:[String],qualities:[String],maxCount:Int
    var normalized:Self {
        let sizeSet=Set(sizes),qualitySet=Set(qualities)
        return .init(sizes:NexusImageOptions.sizes.filter{$0=="auto" || sizeSet.contains($0)},
                     qualities:NexusImageOptions.qualities.filter{$0=="auto" || qualitySet.contains($0)},maxCount:max(1,min(maxCount,3)))
    }
    func accepts(_ input:NexusImageOptions)->Bool {
        let n=normalized
        return n.sizes.contains(input.size) && n.qualities.contains(input.quality) && (1...n.maxCount).contains(input.count)
    }
    func conform(_ input:NexusImageOptions)->NexusImageOptions {
        let n=normalized
        return .init(size:n.sizes.contains(input.size) ? input.size:"auto",quality:n.qualities.contains(input.quality) ? input.quality:"auto",count:min(n.maxCount,max(1,input.count)))
    }
}
