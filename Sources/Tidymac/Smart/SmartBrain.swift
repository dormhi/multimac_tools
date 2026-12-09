import Foundation

// MARK: - Ek bağlam (öğrenilmiş hafıza)

/// Bir önerinin "geçmişte buna benzer kararlar" bilgisi: tür ve grup (aynı uygulama / proje / klasör)
/// bazında kabul oranı, ne kadar kanıt olduğu ve diskin ne kadar dolu olduğu.
enum SmartExtras {
    static let count = 4

    /// Aynı uygulamanın, projenin ya da klasörün öğelerini birlikte hatırlamak için anahtar.
    static func group(_ path: String) -> String {
        let home = NSHomeDirectory() + "/"
        for root in Prefs.roots where path.hasPrefix(root + "/") {
            let rest = path.dropFirst(root.count + 1).split(separator: "/")
            return "proj:" + (rest.first.map(String.init) ?? root)
        }
        let rel = path.hasPrefix(home) ? String(path.dropFirst(home.count)) : path
        let parts = rel.split(separator: "/").map(String.init)
        if parts.first == "Library", parts.count >= 3 { return parts[0...2].joined(separator: "/") }
        return parts.prefix(2).joined(separator: "/")
    }

    /// Beta(1,1) önsel ile kabul oranı: hiç karar yokken 0.5.
    static func rate(_ s: SmartHistory.KindStat?) -> Double {
        guard let s else { return 0.5 }
        return (Double(s.accepted) + 1) / (Double(s.accepted + s.dismissed) + 2)
    }

    static func make(path: String, kind: SmartKind, history h: SmartHistory, diskUsed: Double) -> [Double] {
        let g = h.groups?[group(path)]
        let evidence = Double((g?.accepted ?? 0) + (g?.dismissed ?? 0))
        return [rate(h.kinds[kind.rawValue]), rate(g), min(1, log1p(evidence) / log1p(20)), diskUsed]
    }

    static var diskUsedFraction: Double {
        let d = DiskReader.read()
        return d.total > 0 ? Double(d.used) / Double(d.total) : 0.5
    }
}

// MARK: - Öğrenme örnekleri

/// Kullanıcının (ya da sonucun) verdiği her karar: sinir ağı bunların hepsinden baştan öğrenir.
struct SmartExample: Codable {
    var z: [Float]      // girdi vektörü
    var y: Float        // 1 = temizle, 0 = dokunma
    var w: Float        // güven (dolaylı etiketler yarım ağırlık)
    var d: Int          // gün
}

struct SmartExampleStore: Codable {
    static let capacity = 40_000
    var version = 1
    var items: [SmartExample] = []

    mutating func append(_ new: [SmartExample]) {
        items.append(contentsOf: new)
        if items.count > Self.capacity { items.removeFirst(items.count - Self.capacity) }
    }

    var positives: Int { items.reduce(0) { $0 + ($1.y >= 0.5 ? 1 : 0) } }
    var negatives: Int { items.count - positives }
}

// MARK: - Sinir ağı

/// Küçük çok katmanlı ağ: girdi → 32 → 16 → 1 (tanh, sigmoid çıkış).
/// Doğrusal modelin göremediği birleşimleri öğrenir: "büyük AMA uygulaması açık", "bu projenin kalıntısını hep siliyorum" gibi.
struct SmartNet: Codable {
    static let inputSize = SmartFeature.allCases.count + SmartKind.allCases.count + SmartExtras.count
    static let h1 = 32
    static let h2 = 16

    var w1: [Float]
    var b1: [Float]
    var w2: [Float]
    var b2: [Float]
    var w3: [Float]
    var b3: Float
    var trainedOn = 0
    var loss: Float = 0

    init(seed: UInt64 = 0x5EED) {
        var rng = SplitMix(seed)
        func layer(_ n: Int, _ fanIn: Int) -> [Float] {
            let scale = Float(sqrt(1.0 / Double(fanIn)))
            return (0..<n).map { _ in Float(rng.nextGaussian()) * scale }
        }
        w1 = layer(Self.h1 * Self.inputSize, Self.inputSize)
        b1 = Array(repeating: 0, count: Self.h1)
        w2 = layer(Self.h2 * Self.h1, Self.h1)
        b2 = Array(repeating: 0, count: Self.h2)
        w3 = layer(Self.h2, Self.h2)
        b3 = 0
    }

    static func input(_ x: FeatureVector, kind: SmartKind, extras: [Double]) -> [Float] {
        var z = x.map(Float.init)
        for k in SmartKind.allCases { z.append(k == kind ? 1 : 0) }
        z += extras.map(Float.init)
        return z
    }

    var isValid: Bool { w1.count == Self.h1 * Self.inputSize }

    func predict(_ z: [Float]) -> Double {
        var a1 = [Float](repeating: 0, count: Self.h1)
        var a2 = [Float](repeating: 0, count: Self.h2)
        forward(z, &a1, &a2)
        var o = b3
        for j in 0..<Self.h2 { o += w3[j] * a2[j] }
        return 1 / (1 + exp(-Double(o)))
    }

    private func forward(_ z: [Float], _ a1: inout [Float], _ a2: inout [Float]) {
        let n = Self.inputSize
        for i in 0..<Self.h1 {
            var s = b1[i]
            let row = i * n
            for k in 0..<min(n, z.count) { s += w1[row + k] * z[k] }
            a1[i] = tanh(s)
        }
        for i in 0..<Self.h2 {
            var s = b2[i]
            let row = i * Self.h1
            for k in 0..<Self.h1 { s += w2[row + k] * a1[k] }
            a2[i] = tanh(s)
        }
    }

    /// Örneklerin tamamından (ağırlıklı, eskiler daha az etkili) Adam ile eğitir. Mevcut ağırlıklardan devam eder.
    mutating func train(on store: SmartExampleStore, today: Int) {
        let data = store.items
        guard !data.isEmpty else { return }
        // Sınıf dengesi: az olan sınıfın örnekleri daha ağır sayılır.
        let pos = max(1, store.positives), neg = max(1, store.negatives)
        let posW = Float(Double(data.count) / Double(2 * pos)), negW = Float(Double(data.count) / Double(2 * neg))
        let weights: [Float] = data.map { e in
            let age = Float(max(0, today - e.d))
            return e.w * (e.y >= 0.5 ? posW : negW) * pow(0.5, age / 120)
        }

        var params = w1 + b1 + w2 + b2 + w3 + [b3]
        var m = [Float](repeating: 0, count: params.count)
        var v = [Float](repeating: 0, count: params.count)
        let lr: Float = 0.01, beta1: Float = 0.9, beta2: Float = 0.999, eps: Float = 1e-8, l2: Float = 1e-4
        let steps = min(3_000, 300 + data.count * 8)
        let batch = min(32, data.count)
        var rng = SplitMix(UInt64(data.count) &* 2654435761 &+ UInt64(today))
        var a1 = [Float](repeating: 0, count: Self.h1)
        var a2 = [Float](repeating: 0, count: Self.h2)
        var lossSum: Float = 0
        var lossCount: Float = 0

        let o1 = 0, o2 = o1 + w1.count, o3 = o2 + b1.count, o4 = o3 + w2.count, o5 = o4 + b2.count, o6 = o5 + w3.count
        for step in 1...steps {
            var grad = [Float](repeating: 0, count: params.count)
            var batchLoss: Float = 0
            for _ in 0..<batch {
                let idx = Int(rng.next() % UInt64(data.count))
                let e = data[idx]
                let sw = weights[idx]
                let z = e.z
                let n = Self.inputSize
                // ileri
                for i in 0..<Self.h1 {
                    var s = params[o2 + i]
                    let row = o1 + i * n
                    for k in 0..<min(n, z.count) { s += params[row + k] * z[k] }
                    a1[i] = tanh(s)
                }
                for i in 0..<Self.h2 {
                    var s = params[o4 + i]
                    let row = o3 + i * Self.h1
                    for k in 0..<Self.h1 { s += params[row + k] * a1[k] }
                    a2[i] = tanh(s)
                }
                var o = params[o6]
                for j in 0..<Self.h2 { o += params[o5 + j] * a2[j] }
                let p = 1 / (1 + exp(-o))
                let pc = min(max(p, 1e-6), 1 - 1e-6)
                batchLoss += -sw * (e.y * log(pc) + (1 - e.y) * log(1 - pc))
                // geri
                let dO = sw * (p - e.y)
                grad[o6] += dO
                var d2 = [Float](repeating: 0, count: Self.h2)
                for j in 0..<Self.h2 {
                    grad[o5 + j] += dO * a2[j]
                    d2[j] = dO * params[o5 + j] * (1 - a2[j] * a2[j])
                }
                var d1 = [Float](repeating: 0, count: Self.h1)
                for i in 0..<Self.h2 {
                    grad[o4 + i] += d2[i]
                    let row = o3 + i * Self.h1
                    for k in 0..<Self.h1 {
                        grad[row + k] += d2[i] * a1[k]
                        d1[k] += d2[i] * params[row + k]
                    }
                }
                for i in 0..<Self.h1 {
                    let d = d1[i] * (1 - a1[i] * a1[i])
                    grad[o2 + i] += d
                    let row = o1 + i * n
                    for k in 0..<min(n, z.count) { grad[row + k] += d * z[k] }
                }
            }
            lossSum += batchLoss / Float(batch)
            lossCount += 1
            let t = Float(step)
            let c1 = 1 - pow(beta1, t), c2 = 1 - pow(beta2, t)
            for i in params.indices {
                let g = grad[i] / Float(batch) + l2 * params[i]
                m[i] = beta1 * m[i] + (1 - beta1) * g
                v[i] = beta2 * v[i] + (1 - beta2) * g * g
                params[i] -= lr * (m[i] / c1) / (sqrt(v[i] / c2) + eps)
            }
        }
        w1 = Array(params[o1..<o2]); b1 = Array(params[o2..<o3])
        w2 = Array(params[o3..<o4]); b2 = Array(params[o4..<o5])
        w3 = Array(params[o5..<o6]); b3 = params[o6]
        trainedOn = data.count
        loss = lossCount > 0 ? lossSum / lossCount : 0
    }
}

/// Tekrarlanabilir rastgele sayılar (ağın başlangıcı ve örnek seçimi).
struct SplitMix {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func nextGaussian() -> Double {
        let u1 = max(Double(next() >> 11) / Double(1 << 53), 1e-12)
        let u2 = Double(next() >> 11) / Double(1 << 53)
        return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
    }
}
