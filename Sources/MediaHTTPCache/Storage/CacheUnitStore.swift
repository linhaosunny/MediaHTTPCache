//
//  CacheUnitStore.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataUnitQueue: JSON persistence of all units.
//

import Foundation

/// Owns the in-memory unit list and persists it as JSON.
final class CacheUnitStore {

    private let lock = NSLock()
    private let path: String
    private var units: [CacheUnit] = []

    init(path: String) {
        self.path = path
        if let data = FileManager.default.contents(atPath: path) {
            do {
                let snapshots = try JSONDecoder().decode([CacheUnitSnapshot].self, from: data)
                units = snapshots.map { CacheUnit(snapshot: $0) }
            } catch {
                Log.shared.log(.unitStore, "Restore failed : \(error.localizedDescription)")
                units = []
            }
        }
        Log.shared.log(.unitStore, "Init store, units : \(units.count)")
    }

    var allUnits: [CacheUnit] {
        lock.lock()
        defer { lock.unlock() }
        return units
    }

    func unit(withKey key: String) -> CacheUnit? {
        guard !key.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return units.first { $0.key == key }
    }

    func put(_ unit: CacheUnit) {
        lock.lock()
        defer { lock.unlock() }
        if !units.contains(where: { $0 === unit }) {
            units.append(unit)
        }
    }

    func pop(_ unit: CacheUnit) {
        lock.lock()
        defer { lock.unlock() }
        units.removeAll { $0 === unit }
    }

    /// Writes the metadata of every unit to disk.
    func archive() {
        lock.lock()
        let snapshots = units.map { $0.snapshot }
        lock.unlock()
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(snapshots)
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            Log.shared.log(.unitStore, "Archive - End, units : \(snapshots.count)")
        } catch {
            Log.shared.log(.unitStore, "Archive failed : \(error.localizedDescription)")
        }
    }
}
