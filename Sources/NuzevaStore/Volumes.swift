import Foundation
import NuzevaCore

/// A folder remembered by the identity of its drive as well as its path, so a renamed or remounted drive is still recognized
/// and a different drive with the same name is not.
public struct PlaceRef: Codable, Sendable, Equatable {
    public var path: String
    public var volumeUUID: String?
    public var volumeName: String
    public var insideVolume: String
    public var isInternal: Bool

    public init(url: URL) throws {
        let real = url.resolvingSymlinksInPath().standardizedFileURL
        let v = try real.resourceValues(forKeys: [.volumeURLKey, .volumeUUIDStringKey, .volumeNameKey, .volumeIsInternalKey])
        path = real.path
        volumeUUID = v.volumeUUIDString
        volumeName = v.volumeName ?? "Disk"
        isInternal = v.volumeIsInternal ?? true
        let mount = v.volume?.path ?? "/"
        insideVolume = mount == "/" ? real.path : String(real.path.dropFirst(mount.count))
    }

    /// The folder's current location, or nil when its drive is missing or a different drive has taken its place.
    public func resolve() -> URL? {
        let fm = FileManager.default
        let known = URL(fileURLWithPath: path, isDirectory: true)
        if fm.fileExists(atPath: path) {
            guard let volumeUUID else { return known }
            let now = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
            if now == volumeUUID { return known }
        }
        guard let volumeUUID, path.hasPrefix("/Volumes/") else { return nil }
        for mount in fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeUUIDStringKey], options: []) ?? [] {
            guard (try? mount.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) == volumeUUID else { continue }
            let candidate = URL(fileURLWithPath: mount.path + insideVolume, isDirectory: true)
            if fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }
}

public struct VolumeInfo: Sendable, Identifiable, Equatable {
    public var id: String { path }
    public let name: String, path: String, format: String, isInternal: Bool, writable: Bool, free: Int64, total: Int64
    public static func of(_ url: URL) -> VolumeInfo? {
        guard let v = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeLocalizedFormatDescriptionKey, .volumeIsInternalKey, .volumeIsReadOnlyKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]) else { return nil }
        let free = v.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? $0 : nil } ?? Int64(v.volumeAvailableCapacity ?? 0)
        return VolumeInfo(name: v.volumeName ?? "Disk", path: url.path, format: v.volumeLocalizedFormatDescription ?? "", isInternal: v.volumeIsInternal ?? true, writable: !(v.volumeIsReadOnly ?? false), free: free, total: Int64(v.volumeTotalCapacity ?? 0))
    }
    public static func external() -> [VolumeInfo] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [])
            .filter { $0.path.hasPrefix("/Volumes/") }.compactMap { of($0) }.filter(\.writable)
    }
}
