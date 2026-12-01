import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// Hızlı ekleme alanı: gerçek karo ölçülerinde (küçük 146 pt, geniş 232 pt) taşmasız ve yükseklik değiştirmeden.
@MainActor
final class QuickEntryRenderingTests: LocalizedTestCase {
    private enum Scene: CaseIterable {
        case quiet, list, month, permission

        var hint: IslandContentHint.CalendarKind {
            switch self {
            case .quiet: return .quiet
            case .list: return .list(rows: 3)
            case .month: return .month
            case .permission: return .permission
            }
        }
    }

    private enum Stage: CaseIterable {
        case collapsed, expandedEmpty, preview, saved, failed
    }

    /// Küçük karo: 4 birimlik düzenleme ızgarasının bir birimi; geniş karo: sabit takvim genişliği.
    private var tileWidths: [(String, CGFloat)] {
        [("küçük", IslandHomeLayout.editUnitWidth(width: IslandLayoutMetrics.compactWidth - 2 * IslandLayoutMetrics.outerPadding)),
         ("geniş", IslandLayoutMetrics.calendarWidth)]
    }

    private func makeModel(_ scene: Scene) -> IslandModel {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        let now = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
        switch scene {
        case .quiet:
            model.setCalendarState(IslandCalendarState(status: .available, entries: []))
        case .list, .month:
            func event(_ title: String, _ hour: Int, _ hex: String) -> CalendarEvent {
                let start = Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: now) ?? now
                return CalendarEvent(title: title, timeRange: "", startDate: start, endDate: start.addingTimeInterval(3600), calendarColorHex: hex)
            }
            let snapshot = CalendarSnapshot(status: .available, events: [], meetingEvents: [
                event("Tasarım gözden geçirme", 9, "FF9F0A"),
                event("Haftalık eşitleme toplantısı", 11, "30D158"),
                event("Ali ile birebir görüşme", 14, "0A84FF")
            ])
            model.setCalendarState(IslandModel.calendarState(from: snapshot, now: now))
            if scene == .month { model.calendarMode = .month }
        case .permission:
            model.setCalendarState(IslandCalendarState(status: .needsPermission, entries: []))
        }
        return model
    }

    private func makeQuickAdd(_ stage: Stage) -> QuickAddModel {
        let quickAdd = QuickAddModel(writer: nil)
        switch stage {
        case .collapsed: break
        case .expandedEmpty: quickAdd.expand()
        case .preview:
            quickAdd.expand()
            quickAdd.text = "Yarın 15:00 çok uzun bir toplantı başlığı #iş @ofis"
        case .saved: quickAdd.setFeedback(.saved(L10n.tr("Takvime eklendi")))
        case .failed:
            quickAdd.expand()
            quickAdd.text = "süt al"
            quickAdd.setFeedback(.failed(L10n.tr("Anımsatıcı izni yok")))
        }
        return quickAdd
    }

    private func tile(_ scene: Scene, _ stage: Stage, width: CGFloat, light: Bool) -> some View {
        IslandCalendarView(model: makeModel(scene), quickAdd: makeQuickAdd(stage))
            .environment(\.widgetPanelIsLight, light)
    }

    private func alphaBounds(_ bitmap: NSBitmapImageRep, scale: CGFloat) -> CGRect? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    func testTileNeverOverflowsAndKeepsItsHeight() throws {
        let margin: CGFloat = 20
        for (sizeName, width) in tileWidths {
            for scene in Scene.allCases {
                let height = IslandLayoutMetrics.calendarHeight(scene.hint)
                var baselineHeight: CGFloat?
                for stage in Stage.allCases {
                    // Yükseklik: alan açılınca, çip görününce karo büyümez.
                    let host = NSHostingView(rootView: tile(scene, stage, width: width, light: false).frame(width: width))
                    let fitting = host.fittingSize.height
                    XCTAssertLessThanOrEqual(fitting, height + 0.5, "\(sizeName) \(scene) \(stage) karo yüksekliği aştı: \(fitting)")
                    if let baselineHeight {
                        XCTAssertEqual(fitting, baselineHeight, accuracy: 0.5, "\(sizeName) \(scene) \(stage) yükseklik değişti")
                    } else {
                        baselineHeight = fitting
                    }

                    for light in [false, true] {
                        let canvas = NSSize(width: width + 2 * margin, height: height + 2 * margin)
                        let view = ZStack(alignment: .topLeading) {
                            tile(scene, stage, width: width, light: light)
                                .frame(width: width, height: height, alignment: .top)
                                .offset(x: margin, y: margin)
                        }
                        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
                        let bitmap = try renderTestBitmap(AnyView(view), size: canvas, scale: 2, appearance: NSAppearance(named: light ? .aqua : .darkAqua))
                        let name = "\(sizeName) \(scene) \(stage) \(light ? "açık" : "koyu")"
                        let bounds = try XCTUnwrap(alphaBounds(bitmap, scale: 2), "\(name) boş")
                        XCTAssertGreaterThanOrEqual(bounds.minX, margin - 1.5, "\(name) soldan taşıyor")
                        XCTAssertLessThanOrEqual(bounds.maxX, margin + width + 1.5, "\(name) sağdan taşıyor")
                        XCTAssertGreaterThanOrEqual(bounds.minY, margin - 1.5, "\(name) üstten taşıyor")
                        XCTAssertLessThanOrEqual(bounds.maxY, margin + height + 1.5, "\(name) alttan taşıyor")
                    }
                }
            }
        }
    }

    func testExpandedFieldAndChipChangeThePixels() throws {
        let width = IslandLayoutMetrics.calendarWidth
        let height = IslandLayoutMetrics.calendarHeight(Scene.list.hint)
        func render(_ stage: Stage) throws -> NSBitmapImageRep {
            try renderTestBitmap(AnyView(tile(.list, stage, width: width, light: false)), size: NSSize(width: width, height: height), scale: 2)
        }
        func difference(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, rows: Range<Int>) -> Int {
            var count = 0
            for y in rows { for x in 0..<a.pixelsWide {
                let p = a.colorAt(x: x, y: y), q = b.colorAt(x: x, y: y)
                if abs((p?.alphaComponent ?? 0) - (q?.alphaComponent ?? 0)) > 0.15 { count += 1 }
            } }
            return count
        }
        let collapsed = try render(.collapsed)
        let expanded = try render(.expandedEmpty)
        let preview = try render(.preview)
        if let path = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for (name, bitmap) in [("hizli-ekle-kapali", collapsed), ("hizli-ekle-acik", expanded), ("hizli-ekle-onizleme", preview)] {
                let backdrop = NSImage(size: NSSize(width: width + 20, height: height + 20))
                backdrop.lockFocus()
                NSColor(white: 0.08, alpha: 1).setFill()
                NSRect(origin: .zero, size: backdrop.size).fill()
                let image = NSImage(size: bitmap.size)
                image.addRepresentation(bitmap)
                image.draw(in: NSRect(x: 10, y: 10, width: width, height: height))
                backdrop.unlockFocus()
                if let tiff = backdrop.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try png.write(to: directory.appendingPathComponent("\(name).png"))
                }
            }
        }
        let headerRows = 0..<Int(IslandLayoutMetrics.calendarHeaderHeight * 2)
        let belowHeader = Int((IslandLayoutMetrics.calendarHeaderHeight + IslandLayoutMetrics.calendarHeaderGap) * 2)..<Int(height * 2)
        XCTAssertGreaterThan(difference(collapsed, expanded, rows: headerRows), 40, "alan başlığın yerine geçmeli")
        XCTAssertLessThan(difference(collapsed, expanded, rows: belowHeader), 10, "boş alan girişi girdileri oynatmamalı")
        XCTAssertGreaterThan(difference(expanded, preview, rows: belowHeader), 200, "önizleme çipi görünmeli")
    }

    func testCollapsedHeaderShowsPlusButtonInBothTileSizes() {
        for (sizeName, width) in tileWidths {
            let host = NSHostingView(rootView: tile(.list, .collapsed, width: width, light: false).frame(width: width))
            host.frame = NSRect(x: 0, y: 0, width: width, height: IslandLayoutMetrics.calendarHeight(Scene.list.hint))
            host.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(host.fittingSize.width, width + 0.5, "\(sizeName) başlık sığmıyor")
        }
    }
}
