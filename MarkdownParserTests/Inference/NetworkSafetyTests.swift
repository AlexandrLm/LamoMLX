import Foundation
import Testing

@testable import LamoMLX

struct NetworkSafetyTests {
    @Test func privateAndReservedIPv4IsRejected() {
        let blocked = [
            "http://127.0.0.1/",
            "http://10.1.2.3/",
            "http://172.16.1.1/",
            "http://172.31.255.255/",
            "http://100.64.0.1/",
            "http://192.168.1.1/",
            "http://169.254.169.254/",
            "http://0.0.0.0/",
            "http://224.0.0.1/",
            "http://198.18.0.1/",
            "http://203.0.113.5/",
        ]
        for string in blocked {
            #expect(isAllowed(string) == false, "\(string) must be blocked")
        }
    }

    @Test func privateIPv6AndMappedFormsAreRejected() {
        let blocked = [
            "http://[::1]/",
            "http://[::]/",
            "http://[fc00::1]/",
            "http://[fd12:3456::1]/",
            "http://[fe80::1]/",
            "http://[::ffff:127.0.0.1]/",
            "http://[64:ff9b::a00:1]/",
        ]
        for string in blocked {
            #expect(isAllowed(string) == false, "\(string) must be blocked")
        }
    }

    @Test func localNamesAreRejected() {
        let blocked = [
            "http://localhost/",
            "http://localhost./",
            "http://router.local/",
            "http://chat.localhost/",
        ]
        for string in blocked {
            #expect(isAllowed(string) == false, "\(string) must be blocked")
        }
    }

    @Test func credentialsAndOddPortsAreRejected() {
        let blocked = [
            "https://user:secret@example.com/",
            "https://example.com:8443/",
            "ftp://example.com/file",
            "file:///etc/passwd",
        ]
        for string in blocked {
            #expect(isAllowed(string) == false, "\(string) must be blocked")
        }
    }

    @Test func ordinaryWebURLsAreAllowed() {
        let allowed = [
            "https://example.com/",
            "http://example.com/path?q=1",
            "https://example.com:443/",
            "http://example.com:80/",
        ]
        for string in allowed {
            #expect(isAllowed(string) == true, "\(string) must be allowed")
        }
    }

    @Test func addressClassificationMatchesLiterals() {
        #expect(NetworkSafety.isBlocked(ipLiteral: "8.8.8.8") == false)
        #expect(NetworkSafety.isBlocked(ipLiteral: "127.0.0.1") == true)
        #expect(NetworkSafety.isBlocked(ipLiteral: "2606:4700:4700::1111") == false)
        #expect(NetworkSafety.isBlocked(ipLiteral: "::1") == true)
        #expect(NetworkSafety.isBlocked(ipLiteral: "example.com") == nil)
    }

    @Test func additionalIPv6SpecialRangesAreRejected() {
        let blocked = [
            "http://[2001::1]/",
            "http://[2001:2::1]/",
            "http://[2001:10::1]/",
            "http://[2001:1f::1]/",
            "http://[2001:20::1]/",
            "http://[2001:2f::1]/",
            "http://[fec0::1]/",
            "http://[64:ff9b:1::1]/",
        ]
        for string in blocked {
            #expect(isAllowed(string) == false, "\(string) must be blocked")
        }

        #expect(NetworkSafety.isBlocked(ipLiteral: "2001:4860:4860::8888") == false)
    }

    private func isAllowed(_ string: String) -> Bool {
        guard let url = URL(string: string) else {
            Issue.record("Test URL did not parse: \(string)")
            return false
        }
        return NetworkSafety.isAllowed(url)
    }
}
