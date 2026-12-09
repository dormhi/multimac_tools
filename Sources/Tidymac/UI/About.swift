import AppKit
import SwiftUI

/// "Tidymac Hakkında" penceresi: macOS'un standart paneli, uygulamanın diliyle doldurulmuş.
enum AboutPanel {
    static let repoURL = URL(string: "https://github.com/dormhi/tidymac")!
    static let releasesURL = URL(string: "https://github.com/dormhi/tidymac/releases")!
    static let siteURL = URL(string: "https://dormhi.com")!

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    static var tagline: String {
        L("Küçük Mac'ler için yerel ve hafif bir bakım uygulaması.",
          "A native, lightweight maintenance app for small Macs.",
          "Нативное и лёгкое приложение для обслуживания небольших Mac.")
    }

    @MainActor static func show() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Tidymac",
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "",
        ])
    }

    private static var credits: NSAttributedString {
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        center.paragraphSpacing = 6
        let body: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: center,
        ]
        let muted = body.merging([.foregroundColor: NSColor.secondaryLabelColor]) { $1 }
        let out = NSMutableAttributedString()
        out.append(NSAttributedString(string: tagline + "\n", attributes: body))
        out.append(NSAttributedString(string: L(
            "Menü çubuğundan hızlı temizlik, önbellek otomasyonu, kullanıp bıraktıklarını öğrenen Akıllı Temizlik, depolama haritası ve dürüst bir bellek yöneticisi. Her şey bu Mac'te kalır.\n",
            "Quick clean from the menu bar, cache automation, Smart Cleanup that learns what you leave behind, a storage map and an honest memory manager. Everything stays on this Mac.\n",
            "Быстрая очистка из строки меню, автоматизация кэшей, Умная очистка, которая учится на ваших решениях, карта хранилища и честный менеджер памяти. Всё остаётся на этом Mac.\n"),
            attributes: muted))
        out.append(NSAttributedString(string: "github.com/dormhi/tidymac", attributes: body.merging([.link: repoURL]) { $1 }))
        out.append(NSAttributedString(string: "  ·  ", attributes: muted))
        out.append(NSAttributedString(string: "dormhi.com", attributes: body.merging([.link: siteURL]) { $1 }))
        return out
    }
}

/// Ayarlar'ın en altındaki "Hakkında" bölümü.
struct AboutSection: View {
    var body: some View {
        Section(L("Hakkında", "About", "О программе")) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tidymac").font(.headline)
                    Text(L("Sürüm \(AboutPanel.version)", "Version \(AboutPanel.version)", "Версия \(AboutPanel.version)"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Tidymac Hakkında", "About Tidymac", "О Tidymac")) { AboutPanel.show() }
            }
            HStack {
                Link(L("GitHub sayfası", "GitHub page", "Страница на GitHub"), destination: AboutPanel.repoURL)
                Text("·").foregroundStyle(.tertiary)
                Link(L("Sürümler ve indirme", "Releases and downloads", "Версии и загрузки"), destination: AboutPanel.releasesURL)
                Text("·").foregroundStyle(.tertiary)
                Link("dormhi.com", destination: AboutPanel.siteURL)
                Spacer()
            }
            .font(.callout)
        }
    }
}
