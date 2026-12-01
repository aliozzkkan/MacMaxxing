import Darwin
import Foundation

/// SkyLight (özel sistem çatısı) işlevleri. Kilit ekranının üstünde pencere göstermek için kullanılır.
/// ÖZEL API: macOS güncellemeleriyle imzalar değişebilir veya kalkabilir. Hiçbir sembol bağlanmadan
/// çağrılmaz; eksik herhangi bir zorunlu sembolde `SkyLightLoader.load` `nil` döner ve özellik sessizce devre dışı kalır.
struct SkyLightFunctions {
    typealias MainConnectionID = @convention(c) () -> Int32
    typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> Int32
    typealias SpaceSetAbsoluteLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    typealias SpaceAddWindows = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32
    typealias HideSpaces = @convention(c) (Int32, CFArray) -> Int32
    typealias SpaceDestroy = @convention(c) (Int32, Int32) -> Int32

    let mainConnectionID: MainConnectionID
    let spaceCreate: SpaceCreate
    let spaceSetAbsoluteLevel: SpaceSetAbsoluteLevel
    let showSpaces: ShowSpaces
    let spaceAddWindowsAndRemoveFromSpaces: SpaceAddWindows
    /// Temizlik işlevleri isteğe bağlıdır; yoksa yalnızca pencere kapatılır.
    let hideSpaces: HideSpaces?
    let spaceDestroy: SpaceDestroy?
}

enum SkyLightLoader {
    typealias SymbolLookup = (String) -> UnsafeMutableRawPointer?

    static let frameworkPath = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"

    enum Symbol {
        static let mainConnectionID = "SLSMainConnectionID"
        static let spaceCreate = "SLSSpaceCreate"
        static let spaceSetAbsoluteLevel = "SLSSpaceSetAbsoluteLevel"
        static let showSpaces = "SLSShowSpaces"
        static let spaceAddWindows = "SLSSpaceAddWindowsAndRemoveFromSpaces"
        static let hideSpaces = "SLSHideSpaces"
        static let spaceDestroy = "SLSSpaceDestroy"
    }

    /// Gerçek SkyLight çatısını `dlopen` ile yükler; bulunamazsa her sembol `nil` döner.
    static func systemLookup() -> SymbolLookup {
        guard let handle = dlopen(frameworkPath, RTLD_LAZY) else { return { _ in nil } }
        return { name in dlsym(handle, name) }
    }

    /// Zorunlu sembollerden biri bile eksikse `nil` döner (hiçbir şey çağrılmaz).
    static func load(lookup: SymbolLookup = systemLookup()) -> SkyLightFunctions? {
        guard let connection = lookup(Symbol.mainConnectionID),
              let create = lookup(Symbol.spaceCreate),
              let level = lookup(Symbol.spaceSetAbsoluteLevel),
              let show = lookup(Symbol.showSpaces),
              let add = lookup(Symbol.spaceAddWindows)
        else { return nil }
        return SkyLightFunctions(
            mainConnectionID: unsafeBitCast(connection, to: SkyLightFunctions.MainConnectionID.self),
            spaceCreate: unsafeBitCast(create, to: SkyLightFunctions.SpaceCreate.self),
            spaceSetAbsoluteLevel: unsafeBitCast(level, to: SkyLightFunctions.SpaceSetAbsoluteLevel.self),
            showSpaces: unsafeBitCast(show, to: SkyLightFunctions.ShowSpaces.self),
            spaceAddWindowsAndRemoveFromSpaces: unsafeBitCast(add, to: SkyLightFunctions.SpaceAddWindows.self),
            hideSpaces: lookup(Symbol.hideSpaces).map { unsafeBitCast($0, to: SkyLightFunctions.HideSpaces.self) },
            spaceDestroy: lookup(Symbol.spaceDestroy).map { unsafeBitCast($0, to: SkyLightFunctions.SpaceDestroy.self) }
        )
    }
}

/// Kilit ekranının üstündeki özel uzay: tek bir pencereyi içerir, `teardown` ile eksiksiz kaldırılır.
@MainActor
final class SkyLightSpaceSession {
    /// Açık kaynak uygulamalarda (SkyLightWindow) kullanılan mutlak uzay seviyesi.
    static let absoluteLevel: Int32 = 400
    /// `SLSSpaceAddWindowsAndRemoveFromSpaces` için bilinen seçenek değeri.
    static let addWindowsOptions: Int32 = 7

    private let functions: SkyLightFunctions
    private let connection: Int32
    private let space: Int32
    private var isTornDown = false

    /// Uzay yaratılamazsa `nil`; başarısızlık hiçbir şeyi etkilemez.
    init?(functions: SkyLightFunctions, windowNumber: Int) {
        guard windowNumber > 0 else { return nil }
        let connection = functions.mainConnectionID()
        let space = functions.spaceCreate(connection, 1, 0)
        guard space > 0 else { return nil }
        self.functions = functions
        self.connection = connection
        self.space = space
        _ = functions.spaceSetAbsoluteLevel(connection, space, Self.absoluteLevel)
        _ = functions.showSpaces(connection, [NSNumber(value: space)] as CFArray)
        _ = functions.spaceAddWindowsAndRemoveFromSpaces(
            connection, space, [NSNumber(value: windowNumber)] as CFArray, Self.addWindowsOptions
        )
    }

    func teardown() {
        guard !isTornDown else { return }
        isTornDown = true
        _ = functions.hideSpaces?(connection, [NSNumber(value: space)] as CFArray)
        _ = functions.spaceDestroy?(connection, space)
    }
}
