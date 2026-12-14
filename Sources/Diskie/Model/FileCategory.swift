import SwiftUI

/// Broad buckets used to colour the map and to break a folder down by type.
enum FileCategory: Int, CaseIterable, Identifiable {
    case apps, video, images, audio, documents, archives, code, system, other

    static let count = FileCategory.allCases.count
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .apps: "Apps"
        case .video: "Video"
        case .images: "Images"
        case .audio: "Audio"
        case .documents: "Documents"
        case .archives: "Archives & installers"
        case .code: "Code & dev"
        case .system: "System & data"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .apps: "app.dashed"
        case .video: "film"
        case .images: "photo"
        case .audio: "waveform"
        case .documents: "doc.text"
        case .archives: "shippingbox"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .system: "gearshape.2"
        case .other: "square.dashed"
        }
    }

    var color: Color { Theme.categoryColor(self) }

    private static let table: [String: FileCategory] = {
        var t: [String: FileCategory] = [:]
        func put(_ c: FileCategory, _ exts: String) {
            for e in exts.split(separator: " ") { t[String(e)] = c }
        }
        put(.apps, "app framework appex kext plugin bundle prefpane saver qlgenerator mdimporter xpc dylib")
        put(.video, "mov mp4 m4v mkv avi wmv flv webm mpg mpeg 3gp mts m2ts braw r3d prores fcpbundle")
        put(.images, "jpg jpeg png gif heic heif tif tiff bmp raw cr2 cr3 nef arw dng orf rw2 psd psb ai svg webp ico icns sketch fig xcf exr photoslibrary")
        put(.audio, "mp3 m4a aac wav aif aiff flac alac ogg opus wma caf mid midi logicx band")
        put(.documents, "pdf doc docx xls xlsx ppt pptx pages numbers key txt rtf rtfd md csv epub mobi odt ods odp tex")
        put(.archives, "zip rar 7z tar gz tgz bz2 xz zst lz4 dmg pkg mpkg iso img xip sparseimage sparsebundle vmdk vdi qcow2 ipa apk")
        put(.code, "swift m mm h c cc cpp hpp js mjs ts tsx jsx py rb go rs java kt kts php cs json yaml yml toml xml html css scss sql sh zsh lock map wasm o a class jar pyc xcodeproj xcworkspace xcassets")
        put(.system, "db sqlite sqlite3 sqlite-wal sqlite-shm plist log cache tmp dat bin idx vmem swap core asl tracev3")
        return t
    }()

    static func of(fileName name: String) -> FileCategory {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return .other }
        let ext = name[name.index(after: dot)...].lowercased()
        return table[ext] ?? .other
    }

    /// Directory-like bundles that the Finder shows as a single item.
    static let packageExtensions: Set<String> = [
        "app", "framework", "bundle", "plugin", "appex", "kext", "photoslibrary", "fcpbundle",
        "logicx", "band", "xcodeproj", "xcworkspace", "sparsebundle", "rtfd", "pages", "numbers",
        "key", "musiclibrary", "tvlibrary", "imovielibrary", "lrlibrary", "xcarchive", "playground"
    ]

    static func isPackage(dirName name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return packageExtensions.contains(name[name.index(after: dot)...].lowercased())
    }
}
