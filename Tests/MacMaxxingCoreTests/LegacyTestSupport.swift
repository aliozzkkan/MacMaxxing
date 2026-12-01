@testable import MacMaxxingCore

/// The built-in's own default preferences, as the migration table records them.
func legacyDefaults(_ rawValue: String) -> WidgetPreferences {
    PackageMigrationTable.entry(forLegacy: rawValue)?.defaultPreferences ?? WidgetPreferences()
}
