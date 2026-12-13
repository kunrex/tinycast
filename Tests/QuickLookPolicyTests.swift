import Foundation

@main
@MainActor
struct QuickLookPolicyTests {
    static var failures = 0
    static var passes = 0

    static func main() {
        for name in [
            "a.png", "a.svg", "a.pdf", "a.txt", "a.SWIFT", "a.json", "a.xml", "a.plist", "a.csv", "a.html",
            "a.rtf", "a.docx", "a.xlsx", "a.pptx", "a.ttf", "a.ics", "a.eml", "a.usdz", "a.stl", "a.mp4", "a.mov",
            "a.mp3", "a.flac"
        ] {
            expect(QuickLookPolicy.supports(file(name)), "Quick Look supports \(name)")
        }
        for name in [
            "a.ts", "a.mts", "a.yml", "a.css", "a.zip", "a.rss", "a.xib", "a.mobileconfig", "a.vcf", "a.mid",
            "a.unknownextension", "Makefile", ".gitignore"
        ] {
            expect(!QuickLookPolicy.supports(file(name)), "Quick Look refuses \(name)")
        }
        expect(
            !QuickLookPolicy.supports(file("a.pdf"), isDirectory: true),
            "Quick Look refuses a folder named like a file")

        print("\(passes)/\(passes + failures) passed")
        if failures > 0 { exit(1) }
    }

    static func file(_ name: String) -> URL {
        URL(filePath: "/Users/test/\(name)", directoryHint: .notDirectory)
    }

    static func expect(_ condition: Bool, _ message: String) {
        if condition {
            passes += 1
        } else {
            failures += 1
            print("FAIL: \(message)")
        }
    }
}
