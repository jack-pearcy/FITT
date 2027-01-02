import FittCore
import Observation

/// What is typed for the next set of one exercise. An object of its own, so a
/// change redraws the row that shows it and not the whole workout.
@MainActor
@Observable
final class TypedSetRow {
    /// Nil until something is typed.
    fileprivate(set) var draft: SetDraft?
}

/// What the user has typed for the next set of each exercise, kept with the
/// unit it was typed in. A number typed in pounds must never be read as
/// kilograms, so a row is given back only in the unit it was typed in. In any
/// other unit the row has no typed text and the screen shows its prefill,
/// which is built in the unit in use.
///
/// The workout screen holds it, so a typed row outlives a list row that
/// scrolls away. Only the single rows are observed.
@MainActor
final class TypedSetRows {
    private var rows: [Int64: TypedSetRow] = [:]
    private var units: UnitsPreference?

    /// The object behind the row of an entry. It stays the same one for as long
    /// as the workout is on screen.
    func typed(entryId: Int64) -> TypedSetRow {
        if let row = rows[entryId] { return row }
        let row = TypedSetRow()
        rows[entryId] = row
        return row
    }

    /// The typed row of an entry, or nil when nothing was typed in `units`.
    func row(entryId: Int64, units: UnitsPreference) -> SetDraft? {
        // Read in every case: a view that got nil must still hear of the next change.
        let draft = typed(entryId: entryId).draft
        return self.units == units ? draft : nil
    }

    /// Keeps a typed row. Rows typed in another unit are dropped first.
    func set(_ draft: SetDraft, entryId: Int64, units: UnitsPreference) {
        if self.units != units {
            for row in rows.values { row.draft = nil }
            self.units = units
        }
        typed(entryId: entryId).draft = draft
    }
}
