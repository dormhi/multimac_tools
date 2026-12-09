import AppKit

/// macOS'un salt okunur sistem birimi (/System, /usr, /bin, /sbin). "Tüm Disk" taraması veri birimini gezer;
/// sistem birimi ayrıca taranıp haritaya "macOS sistemi" olarak eklenir. Silinemez (imzalı, mühürlü birim).
enum SystemVolume {
    static let roots = ["/System", "/usr", "/bin", "/sbin"]

    /// Sistem biriminde görünüp aslında veri birimine bağlı yollar (firmlink): iki kez sayılmasın diye atlanır.
    static let skip: Set<String> = {
        var set: Set<String> = ["/System/Volumes"]
        if let text = try? String(contentsOfFile: "/usr/share/firmlinks", encoding: .utf8) {
            for line in text.split(separator: "\n") {
                if let first = line.split(separator: "\t").first, first.hasPrefix("/") { set.insert(String(first)) }
            }
        }
        return set
    }()

    static func contains(_ path: String) -> Bool {
        guard !path.hasPrefix(SafetyClassifier.dataPrefix) else { return false }
        return roots.contains { path == $0 || path.hasPrefix($0 + "/") } && !skip.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    static func scan(token: CancelToken) -> FileNode? {
        let node = FileNode(name: L("macOS sistemi", "macOS system", "Система macOS"), kind: .directory)
        node.absolutePath = "/"
        for root in roots {
            guard let child = DiskScanner.scan(path: root, skip: skip, token: token, progress: { _ in }) else {
                if token.isCancelled { return nil }
                continue
            }
            child.rename((root as NSString).lastPathComponent)
            child.parent = node
            child.deniedPaths = []
            node.children.append(child)
            node.size += child.size
            node.fileCount += child.fileCount
        }
        node.children.sort { $0.size > $1.size }
        return node.size > 0 ? node : nil
    }
}

/// Root yetkisi isteyen klasörler: Tam Disk Erişimi bunları açmaz (sahibi root, izinleri 700).
/// Uygulamanın kendisi şifre isteyen bir yönetici süreci olarak yalnızca bu klasörleri tarar,
/// sonucu dosyaya yazar ve normal ağaçtaki boşluklar onunla doldurulur.
enum AdminScan {
    struct Node: Codable {
        var n: String
        var k: Int          // 0 klasör, 1 dosya, 2 küçük dosyalar
        var s: Int64
        var c: Int
        var i: Int
        var x: Bool         // okunamadı
        var z: Bool         // bellekten atıldı
        var ch: [Node]

        init(_ f: FileNode) {
            n = f.name
            k = f.kind == .file ? 1 : (f.kind == .smallFiles ? 2 : 0)
            s = f.size; c = f.fileCount; i = f.inaccessibleCount
            x = f.isInaccessible; z = f.isCollapsed
            ch = f.children.map(Node.init)
        }

        func make(parent: FileNode?) -> FileNode {
            let f = FileNode(name: n, kind: k == 1 ? .file : (k == 2 ? .smallFiles : .directory), size: s)
            f.fileCount = c; f.inaccessibleCount = i
            f.isInaccessible = x; f.isCollapsed = z
            f.parent = parent
            f.children = ch.map { $0.make(parent: f) }
            return f
        }
    }

    // MARK: Yönetici süreci tarafı

    /// `MultiMac --root-scan <yol-listesi> <çıktı>`: arayüz açılmadan çalışır ve çıkar.
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--root-scan"), args.count > i + 2 else { return }
        let list = (try? String(contentsOfFile: args[i + 1], encoding: .utf8)) ?? ""
        var out: [String: Node] = [:]
        for path in list.split(separator: "\n").map(String.init) where path.hasPrefix("/") {
            if let node = DiskScanner.scan(path: path, pruneBelow: 2_000_000, token: CancelToken(), progress: { _ in }) {
                out[path] = Node(node)
            }
        }
        if let data = try? JSONEncoder().encode(out) {
            FileManager.default.createFile(atPath: args[i + 2], contents: data, attributes: [.posixPermissions: 0o644])
        }
        exit(0)
    }

    // MARK: Uygulama tarafı

    enum Outcome { case done([String: Node]), cancelled, failed(String) }

    /// macOS'un standart yönetici parolası penceresini açar; şifreyi uygulama görmez.
    static func run(paths: [String]) async -> Outcome {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("multimac-admin-\(UUID().uuidString)")
        let listURL = dir.appendingPathComponent("paths.txt")
        let outURL = dir.appendingPathComponent("result.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try paths.joined(separator: "\n").write(to: listURL, atomically: true, encoding: .utf8)
        } catch {
            return .failed(error.localizedDescription)
        }
        guard let exe = Bundle.main.executablePath else { return .failed("executable") }

        func lit(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let lang = UserDefaults.standard.string(forKey: Prefs.appLanguage) ?? "system"
        let prompt = L("MultiMac, yalnızca yöneticinin okuyabildiği sistem klasörlerinin boyutunu ölçmek için izin istiyor. Hiçbir dosya değiştirilmez.",
                       "MultiMac wants to measure the size of system folders that only an administrator can read. No files are changed.",
                       "MultiMac хочет измерить размер системных папок, доступных только администратору. Файлы не изменяются.")
        let script = "do shell script (quoted form of \(lit(exe))) & \" --root-scan \" & (quoted form of \(lit(listURL.path))) & \" \" & (quoted form of \(lit(outURL.path))) & \" -appLanguage \" & (quoted form of \(lit(lang))) with prompt \(lit(prompt)) with administrator privileges"

        let status: (Int32, String) = await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            let err = Pipe()
            p.standardError = err
            p.standardOutput = FileHandle.nullDevice
            do { try p.run() } catch { return (-1, error.localizedDescription) }
            p.waitUntilExit()
            let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return (p.terminationStatus, msg)
        }.value

        if status.0 != 0 {
            return status.1.contains("-128") ? .cancelled : .failed(status.1.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard let data = try? Data(contentsOf: outURL),
              let result = try? JSONDecoder().decode([String: Node].self, from: data) else {
            return .failed(L("Sonuç okunamadı", "Couldn't read the result", "Не удалось прочитать результат"))
        }
        return .done(result)
    }

    /// Yönetici taramasının sonuçlarını ağaca yerleştirir. Kök ve atalarının boyutları güncellenir.
    /// Dönen değer: ağaca eklenen toplam bayt.
    @discardableResult
    static func graft(_ results: [String: Node], into root: FileNode) -> Int64 {
        var added: Int64 = 0
        let base = root.path
        for (path, dto) in results {
            guard path.hasPrefix(base + "/") else { continue }
            let parts = path.dropFirst(base.count + 1).split(separator: "/").map(String.init)
            var node = root
            var exact = true
            for part in parts {
                if let next = node.children.first(where: { $0.name == part && $0.kind == .directory }) {
                    node = next
                } else {
                    exact = false
                    break
                }
            }
            let fresh = dto.make(parent: nil)
            let delta: Int64, fileDelta: Int, solved: Int
            if exact {
                delta = fresh.size - node.size
                fileDelta = fresh.fileCount - node.fileCount
                solved = node.inaccessibleCount - fresh.inaccessibleCount
                node.children = fresh.children
                node.children.forEach { $0.parent = node }
                node.isInaccessible = fresh.isInaccessible
                node.isCollapsed = fresh.isCollapsed
                node.size = fresh.size
                node.fileCount = fresh.fileCount
                node.inaccessibleCount = fresh.inaccessibleCount
            } else {
                // Klasör bellekten atılmış bir üst klasörün içinde: yalnızca boyutu ekle.
                delta = fresh.size
                fileDelta = fresh.fileCount
                solved = 1 - fresh.inaccessibleCount
                node.size += delta
                node.fileCount += fileDelta
                node.inaccessibleCount -= solved
            }
            var p = node.parent
            while let x = p {
                x.size += delta
                x.fileCount += fileDelta
                x.inaccessibleCount -= solved
                x.children.sort { $0.size > $1.size }
                p = x.parent
            }
            added += delta
        }
        root.inaccessibleCount = max(0, root.inaccessibleCount)
        return added
    }
}
