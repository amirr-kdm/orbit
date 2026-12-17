import Foundation

/// Free start and end times for the weekly schedule: every entry still points at a time slot (the rest of Orbit, Today and the phone
/// all read it), but the slots are now made from whatever times you pick (9:15–10:45, a 3 hour class…), not from fixed columns.
extension AppStore {
    /// The slot with exactly these minutes; made when there is none yet. `created` tells whether it is new.
    func slotFor(start: Int, end: Int) -> (slot: TimeSlot, created: Bool) {
        let s = max(0, min(24 * 60 - 5, start)), e = max(s + 5, min(24 * 60, end))
        if let found = settings.timeSlots.first(where: { $0.startMinute == s && $0.endMinute == e }) { return (found, false) }
        let slot = TimeSlot(startMinute: s, endMinute: e)
        settings.timeSlots.append(slot)
        return (slot, true)
    }

    /// Remove a slot nobody uses (one made for a cell that was never saved)
    func removeSlotIfUnused(_ id: UUID) {
        guard !schedule.contains(where: { $0.slotID == id }) else { return }
        settings.timeSlots.removeAll { $0.id == id }
    }

    /// Change when a cell starts and ends. Refused (false) if another cell of the same day already has exactly those times.
    @discardableResult
    func moveEntryTime(_ id: UUID, start: Int, end: Int) -> Bool {
        guard let e = entry(id), !(slot(e.slotID)?.isAnytime ?? false) else { return false }
        let (slot, created) = slotFor(start: start, end: end)
        if schedule.contains(where: { $0.id != id && $0.weekday == e.weekday && $0.slotID == slot.id
                                       && ($0.recurrence == e.recurrence || $0.recurrence == .weekly || e.recurrence == .weekly) }) {
            if created { removeSlotIfUnused(slot.id) }
            return false
        }
        let old = e.slotID
        updateEntry(id) { $0.slotID = slot.id }
        if old != slot.id { removeSlotIfUnused(old) }
        return true
    }
}
