import MacMaxxingCore
import SwiftUI

/// Kulaklık bağlanma kartındaki tek pil halkası.
struct HeadphoneBatteryRing: Equatable, Sendable, Identifiable {
    enum Part: String, Sendable { case left, right, caseBox, single }
    var part: Part
    var percent: Int
    var id: String { part.rawValue }
}

/// Kulaklık bağlanma kartının verisi; saf değer. Yalnızca ad, simge ve yüzdeler taşınır.
struct HeadphoneCardDetail: Equatable, Sendable {
    var name: String
    var symbol: String
    var rings: [HeadphoneBatteryRing]
}

/// Ürün adından simge ve kart verisi; saf mantık.
enum HeadphoneConnection {
    static let cardDuration: TimeInterval = 6

    /// Ada göre en uygun SF Symbol; bilinmeyen kulaklıklar `headphones` olur.
    static func symbol(forName name: String) -> String {
        let lowered = name.lowercased()
        if lowered.contains("airpods") {
            if lowered.contains("max") { return "airpodsmax" }
            if lowered.contains("pro") { return "airpodspro" }
            return "airpods"
        }
        if lowered.contains("beats") {
            let earphones = ["buds", "flex", "fit", "studio buds", "powerbeats", "solo buds"]
            if earphones.contains(where: { lowered.contains($0) }) { return "beats.earphones" }
            return "beats.headphones"
        }
        return "headphones"
    }

    static func isHeadphone(name: String) -> Bool {
        DeviceBatteriesCapability.kind(forName: name) == "headphones"
    }

    /// Bilinen parçalar için halkalar; bilinmeyen değer gizlenir. Parça yoksa tek halka.
    static func rings(percent: Int?, left: Int?, right: Int?, caseLevel: Int?) -> [HeadphoneBatteryRing] {
        var rings: [HeadphoneBatteryRing] = []
        if let left { rings.append(HeadphoneBatteryRing(part: .left, percent: clamp(left))) }
        if let right { rings.append(HeadphoneBatteryRing(part: .right, percent: clamp(right))) }
        if let caseLevel { rings.append(HeadphoneBatteryRing(part: .caseBox, percent: clamp(caseLevel))) }
        if rings.isEmpty, let percent { rings.append(HeadphoneBatteryRing(part: .single, percent: clamp(percent))) }
        return rings
    }

    static func detail(name: String, percent: Int?, left: Int?, right: Int?, caseLevel: Int?) -> HeadphoneCardDetail {
        HeadphoneCardDetail(
            name: name,
            symbol: symbol(forName: name),
            rings: rings(percent: percent, left: left, right: right, caseLevel: caseLevel)
        )
    }

    /// Tek satırlık pil özeti; ör. "Sol %80 · Sağ %70" ya da "%70".
    static func summary(for detail: HeadphoneCardDetail) -> String? {
        let parts = detail.rings.map { ring -> String in
            switch ring.part {
            case .left: return L10n.tr("Sol %\(ring.percent)")
            case .right: return L10n.tr("Sağ %\(ring.percent)")
            case .caseBox: return L10n.tr("Kutu %\(ring.percent)")
            case .single: return "%\(ring.percent)"
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func label(for part: HeadphoneBatteryRing.Part) -> String {
        switch part {
        case .left: return L10n.tr("Sol")
        case .right: return L10n.tr("Sağ")
        case .caseBox: return L10n.tr("Kutu")
        case .single: return L10n.tr("Pil")
        }
    }

    /// `system_profiler` çıktısı → cihazlar; saf, fixture ile test edilir.
    static func devices(fromProfilerJSON data: Data) -> [LiveActivityDevicesSource.Device]? {
        guard let batteries = BluetoothBatterySnapshotParser.parseDevices(data) else { return nil }
        return devices(from: batteries)
    }

    static func devices(from batteries: [BluetoothDeviceBattery]) -> [LiveActivityDevicesSource.Device] {
        batteries.compactMap { battery in
            battery.effectivePercent.map {
                LiveActivityDevicesSource.Device(
                    name: battery.name, percent: $0, left: battery.left, right: battery.right, caseLevel: battery.caseLevel
                )
            }
        }
    }

    /// Kulaklık için bağlanma hapı: ürün simgesi, pil halkası ve açılan kart.
    static func activity(for device: LiveActivityDevicesSource.Device, now: Date) -> LiveActivity {
        let detail = detail(name: device.name, percent: device.percent, left: device.left, right: device.right, caseLevel: device.caseLevel)
        var label = L10n.tr("\(device.name) bağlandı, pil yüzde \(device.percent)")
        if let line = device.detailLine { label += ", " + line }
        return LiveActivity(
            id: "devices.\(device.name)",
            kind: .devices,
            priority: 40,
            leading: .symbol(detail.symbol),
            trailing: .ring(progress: Double(device.percent) / 100, label: "%\(device.percent)"),
            tint: device.percent <= 20 ? .orange : .green,
            accessibilityLabel: label,
            expiresAt: now.addingTimeInterval(cardDuration),
            detailLines: device.detailLine.map { [$0] } ?? [],
            headphoneDetail: detail
        )
    }

    /// Pil okunamayan kulaklık: simge ve onay işareti, kartta yalnızca ad.
    static func activityWithoutBattery(name: String, now: Date) -> LiveActivity {
        LiveActivity(
            id: "devices.\(name)",
            kind: .devices,
            priority: 40,
            leading: .symbol(symbol(forName: name)),
            trailing: .symbol("checkmark.circle.fill"),
            tint: .green,
            accessibilityLabel: L10n.tr("\(name) bağlandı"),
            expiresAt: now.addingTimeInterval(cardDuration),
            headphoneDetail: HeadphoneCardDetail(name: name, symbol: symbol(forName: name), rings: [])
        )
    }

    private static func clamp(_ value: Int) -> Int { min(100, max(0, value)) }
}

/// Kartın içeriği: başlık satırı ve pil halkaları. Hareketi azalt açıksa yalnızca solar.
struct HeadphoneCardContent: View {
    static let width: CGFloat = 250
    static let headerHeight: CGFloat = 20
    static let ringDiameter: CGFloat = 44
    static let padding: CGFloat = 12

    let detail: HeadphoneCardDetail
    var tint: Color = .green

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    static func height(for detail: HeadphoneCardDetail) -> CGFloat {
        let ringsBlock: CGFloat = detail.rings.isEmpty ? 0 : 10 + ringDiameter + 6 + 14
        return padding * 2 + headerHeight + ringsBlock
    }

    var body: some View {
        VStack(spacing: 10) {
            header
            if !detail.rings.isEmpty { ringsRow }
        }
        .padding(Self.padding)
        .frame(width: Self.width, height: Self.height(for: detail), alignment: .top)
        .opacity(appeared ? 1 : 0)
        .scaleEffect(reduceMotion || appeared ? 1 : 0.92, anchor: .top)
        .onAppear {
            let animation: Animation = reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.4, dampingFraction: 0.78)
            withAnimation(animation) { appeared = true }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: detail.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
            Text(detail.name)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .frame(height: Self.headerHeight)
    }

    private var ringsRow: some View {
        HStack(spacing: 18) {
            ForEach(detail.rings) { ring in
                ringCell(ring)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func ringCell(_ ring: HeadphoneBatteryRing) -> some View {
        let ringTint: Color = ring.percent <= 20 ? .orange : tint
        let progress = appeared ? Double(ring.percent) / 100 : 0
        return VStack(spacing: 4) {
            ZStack {
                LiveActivityRing(progress: progress, tint: ringTint, diameter: Self.ringDiameter)
                Text("\(ring.percent)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
            }
            Text(HeadphoneConnection.label(for: ring.part))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.6))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(HeadphoneConnection.label(for: ring.part)) %\(ring.percent)")
    }
}
