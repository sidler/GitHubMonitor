import AppKit
import Testing
@testable import GitHubMonitorKit

struct SampleAvatarTests {
    @Test("Every sample avatar can be drawn", arguments: Array(SampleAvatars.ids))
    func drawn(id: Int) throws {
        let url = try #require(SampleAvatars.url(id))
        let data = try #require(SampleAvatars.picture(at: url))
        let image = try #require(NSImage(data: data))
        #expect(image.size == NSSize(width: 96, height: 96))
    }

    @Test("The size asked for is the size drawn")
    func sized() throws {
        let url = try #require(URL(string: "https://avatars.example/6?s=48"))
        let image = try #require(SampleAvatars.picture(at: url).flatMap(NSImage.init(data:)))
        #expect(image.size == NSSize(width: 48, height: 48))
    }

    @Test("Any other address is left to the network")
    func others() throws {
        let url = try #require(URL(string: "https://avatars.githubusercontent.com/u/1"))
        #expect(SampleAvatars.picture(at: url) == nil)
    }
}
