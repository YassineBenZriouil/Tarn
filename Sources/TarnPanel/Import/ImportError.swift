import AVFoundation

enum ImportError: LocalizedError {
    case unreadable
    case missing
    case notPermitted
    case noVideo
    case needsFFmpeg(String)
    case diskFull
    case conversion

    var errorDescription: String? {
        switch self {
        case .unreadable: return "This file can't be read. It may be damaged or incomplete."
        case .missing: return "The file isn't there any more. Add it again from where it is now."
        case .notPermitted: return "macOS didn't let Tarn open this file. Allow access in System Settings, Privacy & Security, Files & Folders."
        case .noVideo: return "There's no video in this file."
        case .needsFFmpeg(let kind):
            return "macOS can't read \(kind) files on its own. Install ffmpeg with Homebrew (brew install ffmpeg), then try again."
        case .diskFull: return "There isn't enough free space. Free some up, then try again."
        case .conversion: return "This video couldn't be converted. Try exporting it as MP4 first."
        }
    }

    /// Turns a framework error into one a person can act on.
    static func plain(_ error: Error) -> Error {
        if error is ImportError || error is CancellationError { return error }
        var next: NSError? = error as NSError
        while let current = next {
            if current.domain == NSPOSIXErrorDomain, current.code == Int(ENOSPC) { return ImportError.diskFull }
            if current.domain == NSCocoaErrorDomain, current.code == NSFileWriteOutOfSpaceError { return ImportError.diskFull }
            if current.domain == AVFoundationErrorDomain, current.code == AVError.diskFull.rawValue { return ImportError.diskFull }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return ImportError.conversion
    }
}
