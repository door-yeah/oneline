import Foundation

// "금 7시 회식 #공유"처럼 문장에 붙인 #태그를 떼어낸다.
// 태그는 어느 캘린더(미리알림 목록)에 넣을지 고르는 데 쓴다.
enum CalendarTag {
    // 첫 번째 태그와, 태그를 모두 뺀 나머지 문장
    static func extract(_ text: String) -> (tag: String?, rest: String) {
        guard let regex = try? NSRegularExpression(pattern: #"(?:^|\s)#([^\s#]+)"#) else { return (nil, text) }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard let first = matches.first else { return (nil, text) }
        let tag = ns.substring(with: first.range(at: 1))
        var rest = text
        for m in matches.reversed() {
            rest = (rest as NSString).replacingCharacters(in: m.range, with: " ")
        }
        return (tag, rest)
    }

    // 이름 비교용: 대소문자와 띄어쓰기를 무시한다
    static func normalize(_ s: String) -> String {
        s.lowercased().filter { !$0.isWhitespace }
    }

    // 태그와 가장 잘 맞는 이름: 똑같은 이름 → 이름의 앞부분 → 이름 안에 포함 순서
    static func bestMatch<T>(_ tag: String, in items: [T], name: (T) -> String) -> T? {
        let key = normalize(tag)
        guard !key.isEmpty else { return nil }
        return items.first { normalize(name($0)) == key }
            ?? items.first { normalize(name($0)).hasPrefix(key) }
            ?? items.first { normalize(name($0)).contains(key) }
    }
}
