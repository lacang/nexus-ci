#if os(iOS)
import UIKit
import ImageIO

/// Bound the image before putting it in a conversation's transient attachment list.
enum NexusQuickPhotoCodec {
    nonisolated static func jpeg(_ sourceData:Data) -> Data? {
        let options:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                      kCGImageSourceCreateThumbnailWithTransform:true,
                                      kCGImageSourceThumbnailMaxPixelSize:2048]
        guard sourceData.count <= 24 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(sourceData as CFData,nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary),
              let result = UIImage(cgImage:cg).jpegData(compressionQuality:0.72),
              result.count < 4_000_000 else { return nil }
        return result
    }
    @MainActor static func jpeg(_ image:UIImage) -> Data? {
        let maxSide = max(image.size.width,image.size.height)
        guard maxSide.isFinite, maxSide > 0, image.size.width > 0, image.size.height > 0 else { return nil }
        let factor = min(1,2048/maxSide)
        let size = CGSize(width:max(1,(image.size.width*factor).rounded()),height:max(1,(image.size.height*factor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size:size,format:format).image { _ in image.draw(in:CGRect(origin:.zero,size:size)) }
        guard let result = rendered.jpegData(compressionQuality:0.72), result.count < 4_000_000 else { return nil }
        return result
    }
}
#endif
