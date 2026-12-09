import AppKit
import QuartzCore

/// `Tidymac --scrolltest <sekme>`: ana pencereyi o sekmede açar, kaydırma olayları gönderip
/// her karenin süresini ölçer, sonuçları yazar ve çıkar (akıcılık ölçümü için; hiçbir şeyi değiştirmez).
@MainActor
enum ScrollTest {
    static var isRequested: Bool { CommandLine.arguments.contains("--scrolltest") }

    nonisolated(unsafe) static var frames: [CFTimeInterval] = []
    private static var link: CADisplayLink?
    private final class Target: NSObject {
        @objc func tick(_ l: CADisplayLink) { ScrollTest.frames.append(l.timestamp) }
    }
    private static let target = Target()

    static func run() async {
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width > 600 }),
              let content = window.contentView else { print("pencere yok", NSApp.windows.map { "\($0.className) \($0.isVisible) \($0.frame)" }); exit(1) }
        let scrolls = allScrollViews(content).filter { ($0.documentView?.frame.height ?? 0) > $0.frame.height + 50 }
        guard let scroll = scrolls.max(by: { $0.frame.width < $1.frame.width }) else { print("kaydırılabilir alan yok"); exit(1) }
        let l = content.displayLink(target: target, selector: #selector(Target.tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        let point = scroll.convert(NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: nil)
        if ProcessInfo.processInfo.environment["TIDY_HOVER"] != nil {
            // İmleç içeriğin üstünde dursun: gerçek kullanımda satırların "üzerine gelme" vurgusu da çalışır.
            let p = window.convertPoint(toScreen: point)
            let screenH = NSScreen.screens.first?.frame.height ?? 0
            CGWarpMouseCursorPosition(CGPoint(x: p.x, y: screenH - p.y))
        }
        let started = CACurrentMediaTime()
        // 2 sn aşağı, 2 sn yukarı; 120 Hz'de piksel kaydırma (trackpad benzeri)
        for phase in 0..<2 {
            let dir: Int32 = phase == 0 ? -6 : 6
            for _ in 0..<240 {
                if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dir, wheel2: 0, wheel3: 0) {
                    cg.location = window.convertPoint(toScreen: point)
                    if let ev = NSEvent(cgEvent: cg) { window.sendEvent(ev) }
                }
                try? await Task.sleep(nanoseconds: 8_333_333)
            }
        }
        let total = CACurrentMediaTime() - started
        l.invalidate()
        let dts = zip(frames.dropFirst(), frames).map { $0 - $1 }
        let expected = dts.sorted()[dts.count / 2]
        let late = dts.filter { $0 > expected * 1.5 }
        let fps = Double(dts.count) / total
        print(String(format: "== Kaydırma testi: %@ · %d kare · %.0f fps ort. · ekran %.0f Hz · geciken %d (%%%.0f) · en kötü %.0f ms",
                     CommandLine.arguments.drop { $0 != "--scrolltest" }.dropFirst().first ?? "?",
                     dts.count, fps, 1 / expected, late.count, Double(late.count) / Double(max(1, dts.count)) * 100,
                     (dts.max() ?? 0) * 1000))
        exit(0)
    }

    private static func allScrollViews(_ v: NSView) -> [NSScrollView] {
        var out: [NSScrollView] = []
        if let s = v as? NSScrollView { out.append(s) }
        for sub in v.subviews { out += allScrollViews(sub) }
        return out
    }
}
