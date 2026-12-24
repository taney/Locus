import Foundation

/// Swaps IPv4 source and destination so packets sent to the fake peer
/// come back to the tunnel interface. Zero bytes leave the device.
enum LoopbackPacketRewriter {
    static let ipv4HeaderMinimum = 20
    static let afInet: Int32 = 2

    /// In-place rewrite of one IPv4 packet. Non-IPv4 or short buffers are left unchanged.
    @discardableResult
    static func rewriteIPv4Packet(_ packet: inout Data, protocolFamily: Int32 = afInet) -> Bool {
        guard protocolFamily == afInet, packet.count >= ipv4HeaderMinimum else { return false }
        return packet.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress, buffer.count >= ipv4HeaderMinimum else { return false }
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            // IPv4 header: src at offset 12, dst at offset 16 (4 bytes each).
            var src = [UInt8](repeating: 0, count: 4)
            var dst = [UInt8](repeating: 0, count: 4)
            for i in 0..<4 {
                src[i] = bytes[12 + i]
                dst[i] = bytes[16 + i]
            }
            for i in 0..<4 {
                bytes[12 + i] = dst[i]
                bytes[16 + i] = src[i]
            }
            return true
        }
    }

    static func rewrittenCopy(of packet: Data, protocolFamily: Int32 = afInet) -> Data {
        var copy = packet
        rewriteIPv4Packet(&copy, protocolFamily: protocolFamily)
        return copy
    }
}
