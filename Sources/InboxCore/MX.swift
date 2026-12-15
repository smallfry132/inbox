import dnssd
import Foundation

/// A domain's mail servers (MX records), asked of the system's own resolver: no lookup service
/// in between, so the domain goes nowhere it wouldn't for any mail sent to it.
public enum MX {
    public static func hosts(_ domain: String) async -> [String] {
        await withCheckedContinuation { done in
            DispatchQueue.global().async { done.resume(returning: lookup(domain)) }
        }
    }

    /// Blocks for at most a few seconds; an unknown domain or no answer is no hosts.
    static func lookup(_ domain: String, timeout: Int32 = 3000) -> [String] {
        final class Replies { var hosts: [String] = []; var done = false }
        let replies = Replies()
        var ref: DNSServiceRef?
        let status = DNSServiceQueryRecord(&ref, 0, 0, domain, UInt16(kDNSServiceType_MX), UInt16(kDNSServiceClass_IN),
            { _, flags, _, error, _, _, _, length, data, _, context in
                let replies = Unmanaged<Replies>.fromOpaque(context!).takeUnretainedValue()
                if error == kDNSServiceErr_NoError, let data, let host = MX.host([UInt8](UnsafeRawBufferPointer(start: data, count: Int(length)))) {
                    replies.hosts.append(host)
                }
                // The last of a batch of answers comes without "more coming".
                replies.done = flags & kDNSServiceFlagsMoreComing == 0
            }, Unmanaged.passUnretained(replies).toOpaque())
        guard status == kDNSServiceErr_NoError, let ref else { return [] }
        defer { DNSServiceRefDeallocate(ref) }
        var socket = pollfd(fd: DNSServiceRefSockFD(ref), events: Int16(POLLIN), revents: 0)
        while !replies.done, poll(&socket, 1, timeout) > 0, DNSServiceProcessResult(ref) == kDNSServiceErr_NoError {}
        return replies.hosts
    }

    /// MX record data: a 16-bit preference, then the host as length-prefixed labels, uncompressed
    /// as the resolver hands it over.
    static func host(_ rdata: [UInt8]) -> String? {
        var labels: [String] = []
        var i = 2
        while i < rdata.count, rdata[i] != 0 {
            let n = Int(rdata[i])
            // 64 and up is a compression pointer, which the resolver doesn't leave in.
            guard n < 64, i + 1 + n <= rdata.count else { return nil }
            labels.append(String(decoding: rdata[(i + 1)..<(i + 1 + n)], as: UTF8.self))
            i += 1 + n
        }
        return labels.isEmpty ? nil : labels.joined(separator: ".").lowercased()
    }
}
