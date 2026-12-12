import Darwin

public enum LocalFolder: Equatable {
    case empty, missing, occupied, notDirectory, unavailable

    public var canSave: Bool { self == .empty || self == .missing }

    // Probe just the first real entry, including hidden files. Never create
    // anything while editing. Connect checks the directory again before SSHFS.
    public static func inspect(_ path: String) -> LocalFolder {
        guard let directory = opendir(path) else {
            switch errno {
            case ENOENT: return .missing
            case ENOTDIR: return .notDirectory
            default: return .unavailable
            }
        }
        defer { closedir(directory) }
        let dot = CChar(UInt8(ascii: "."))
        errno = 0
        while let entry = readdir(directory) {
            let item = entry.pointee
            if item.d_name.0 == dot && (item.d_namlen == 1 || (item.d_namlen == 2 && item.d_name.1 == dot)) { continue }
            return .occupied
        }
        return errno == 0 ? .empty : .unavailable
    }
}
