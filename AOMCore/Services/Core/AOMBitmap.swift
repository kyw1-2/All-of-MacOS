import CoreGraphics

/// 7.64 (halving report S9): the 8-bit bitmap context AOM draws into —
/// premultiplied alpha last and device RGB unless a caller says otherwise.
public enum AOMBitmap {
    public static func context(width: Int, height: Int, bytesPerRow: Int = 0,
                               space: CGColorSpace = CGColorSpaceCreateDeviceRGB(),
                               alpha: CGImageAlphaInfo = .premultipliedLast) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                  space: space, bitmapInfo: alpha.rawValue)
    }
}
