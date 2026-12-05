import Foundation

/// A regular expression with the JavaScript semantics the PWA's core relies on: positions and
/// lengths in UTF-16 units (what `m.index` and `slice` count in JS), first match with `exec`.
/// The core is ported line by line from src/lib/*.js, so it keeps the same shape.
final class Re {
    let r: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        do { r = try NSRegularExpression(pattern: pattern, options: options) }
        catch { preconditionFailure("bad regex \(pattern): \(error)") }
    }

    /// `re.exec(s)`: the groups of the first match (nil for a group that did not take part).
    func exec(_ s: String) -> [String?]? {
        let ns = s as NSString
        guard let m = r.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return groups(m, ns)
    }

    /// The first match with its range, for code that cuts the match out.
    func firstMatch(_ s: String) -> NSTextCheckingResult? {
        r.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length))
    }

    func test(_ s: String) -> Bool { firstMatch(s) != nil }

    func matches(_ s: String) -> [NSTextCheckingResult] {
        r.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length))
    }

    func groups(_ m: NSTextCheckingResult, _ ns: NSString) -> [String?] {
        (0..<m.numberOfRanges).map { i in
            let rg = m.range(at: i)
            return rg.location == NSNotFound ? nil : ns.substring(with: rg)
        }
    }

    /// `s.replace(/…/g, '$1')`.
    func replace(_ s: String, _ template: String) -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template)
    }

    /// `s.replace(/…/g, (m, a, b) => …)`; `all: false` replaces only the first match.
    func replace(_ s: String, all: Bool = true, _ f: ([String?]) -> String) -> String {
        let ns = s as NSString
        let found = all ? matches(s) : (firstMatch(s).map { [$0] } ?? [])
        if found.isEmpty { return s }
        var out = ""
        var last = 0
        for m in found {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += f(groups(m, ns))
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}

/// JS string helpers over UTF-16, the units the PWA counts in.
extension String {
    var u16len: Int { (self as NSString).length }

    /// `s.slice(a, b)` with JS clamping.
    func jsSlice(_ a: Int, _ b: Int? = nil) -> String {
        let n = u16len
        let from = Swift.max(0, Swift.min(a < 0 ? n + a : a, n))
        let to = Swift.max(0, Swift.min(b.map { $0 < 0 ? n + $0 : $0 } ?? n, n))
        if to <= from { return "" }
        return (self as NSString).substring(with: NSRange(location: from, length: to - from))
    }

    /// `s.trim()`.
    var jsTrim: String { trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))) }

    /// `s.split(sep)` on a literal separator (keeps empty pieces, as JS does).
    func jsSplit(_ sep: String) -> [String] { components(separatedBy: sep) }
}

/// `parseInt(s, 10)`: the leading integer, or nil (NaN).
func jsParseInt(_ s: String?) -> Int? {
    guard let s else { return nil }
    guard let m = Re("^\\s*([+-]?[0-9]+)").exec(s), let d = m[1] else { return nil }
    return Int(d.hasPrefix("+") ? String(d.dropFirst()) : d)
}

/// `parseFloat(s)`: the leading number, or nil (NaN).
func jsParseFloat(_ s: String?) -> Double? {
    guard let s else { return nil }
    guard let m = Re("^\\s*([+-]?(?:[0-9]+\\.?[0-9]*|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?)").exec(s), let d = m[1] else { return nil }
    return Double(d)
}
