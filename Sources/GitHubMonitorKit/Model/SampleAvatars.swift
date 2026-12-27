import Foundation

/// Faces for the people in the sample content.
///
/// Drawn rather than fetched: GitHub's low user ids look like placeholders
/// and are not -- each is somebody's account, and a screenshot would put
/// their photograph beside an invented name. It also means `--sample`
/// shows faces with no network at all.
enum SampleAvatars {
    /// A reserved name, so a request that slips past the drawings
    /// reaches nobody.
    static let host = "avatars.example"

    /// People 1 to 5, organisations 6 and 7.
    static let ids = 1...7

    static func url(_ id: Int) -> URL? {
        URL(string: "https://\(host)/\(id)")
    }

    /// The drawing behind one of these addresses, as SVG, or nil for any
    /// other address. `?s=` sets the size in points, as it does on GitHub.
    static func picture(at url: URL) -> Data? {
        guard url.host == host, let id = Int(url.lastPathComponent), let drawing = drawing(id) else {
            return nil
        }
        let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "s" }?.value
        let size = asked.flatMap(Int.init) ?? 96
        return Data(
            """
            <svg xmlns="http://www.w3.org/2000/svg" width="\(size)" height="\(size)" viewBox="0 0 100 100">\
            \(drawing)</svg>
            """.utf8
        )
    }

    private static func drawing(_ id: Int) -> String? {
        switch id {
        case 1:
            person(
                ground: "#f4c95d", skin: "#c98a5e", hair: "#3b2417", shirt: "#2f6f8f",
                "<path d=\"M26 47 C24 18 76 18 74 47 L74 62 C68 58 68 48 66 42 C54 44 42 42 36 38 C34 46 32 56 26 62 Z\"/>"
            )
        case 2:
            person(
                ground: "#8fc7b5", skin: "#8d5a3b", hair: "#1c1a1f", shirt: "#e8e4da",
                "<path d=\"M31 42 C29 18 71 18 69 42 C64 34 58 33 50 33 C42 33 36 34 31 42 Z\"/>"
            )
        case 3:
            person(
                ground: "#e58f7b", skin: "#f0c6a4", hair: "#b5512b", shirt: "#39415e",
                "<circle cx=\"50\" cy=\"19\" r=\"9\"/><path d=\"M30 44 C27 18 73 18 70 44 C64 36 60 32 50 32 C40 32 36 36 30 44 Z\"/>"
            )
        case 4:
            person(
                ground: "#a9a3dc", skin: "#e3b08c", hair: "#5b5f6b", shirt: "#3f8f6b",
                "<path d=\"M30 46 C24 34 32 22 42 24 C48 16 62 18 64 25 C74 26 74 38 70 46 C68 38 62 36 56 37 C48 38 36 36 30 46 Z\"/>"
            )
        case 5:
            person(
                ground: "#7fb2e5", skin: "#f2cfb0", hair: "#e0b354", shirt: "#7a3e5d",
                "<path d=\"M30 45 C26 16 73 14 71 45 C66 40 62 34 60 31 C52 38 40 38 30 45 Z\"/>"
            )
        case 6:
            """
            <rect width="100" height="100" fill="#39415e"/>\
            <circle cx="50" cy="50" r="24" fill="none" stroke="#f4c95d" stroke-width="12"/>
            """
        case 7:
            """
            <rect width="100" height="100" fill="#2f6f8f"/>\
            <path d="M50 24 L76 70 L24 70 Z" fill="#ffffff"/>
            """
        default:
            nil
        }
    }

    private static func person(
        ground: String, skin: String, hair: String, shirt: String, _ hairShape: String
    ) -> String {
        """
        <rect width="100" height="100" fill="\(ground)"/>\
        <path fill="\(shirt)" d="M14 104 C14 80 32 74 50 74 C68 74 86 80 86 104 Z"/>\
        <rect x="42" y="58" width="16" height="22" rx="8" fill="\(skin)"/>\
        <ellipse cx="50" cy="47" rx="19" ry="21" fill="\(skin)"/>\
        <g fill="\(hair)">\(hairShape)</g>
        """
    }
}
