//! File categories. The order matches `FileCategory` in Swift
//! (Sources/Diskie/Model/FileCategory.swift): the raw value of a Swift case is
//! the index used here. Keep both lists in step.

use std::collections::HashMap;
use std::sync::OnceLock;

pub const APPS: u8 = 0;
pub const VIDEO: u8 = 1;
pub const IMAGES: u8 = 2;
pub const AUDIO: u8 = 3;
pub const DOCUMENTS: u8 = 4;
pub const ARCHIVES: u8 = 5;
pub const CODE: u8 = 6;
pub const SYSTEM: u8 = 7;
pub const OTHER: u8 = 8;
pub const COUNT: usize = 9;

fn table() -> &'static HashMap<&'static [u8], u8> {
    static T: OnceLock<HashMap<&'static [u8], u8>> = OnceLock::new();
    T.get_or_init(|| {
        let mut t = HashMap::new();
        let mut put = |c: u8, exts: &'static str| {
            for e in exts.split(' ') {
                t.insert(e.as_bytes(), c);
            }
        };
        put(APPS, "app framework appex kext plugin bundle prefpane saver qlgenerator mdimporter xpc dylib");
        put(VIDEO, "mov mp4 m4v mkv avi wmv flv webm mpg mpeg 3gp mts m2ts braw r3d prores fcpbundle");
        put(IMAGES, "jpg jpeg png gif heic heif tif tiff bmp raw cr2 cr3 nef arw dng orf rw2 psd psb ai svg webp ico icns sketch fig xcf exr photoslibrary");
        put(AUDIO, "mp3 m4a aac wav aif aiff flac alac ogg opus wma caf mid midi logicx band");
        put(DOCUMENTS, "pdf doc docx xls xlsx ppt pptx pages numbers key txt rtf rtfd md csv epub mobi odt ods odp tex");
        put(ARCHIVES, "zip rar 7z tar gz tgz bz2 xz zst lz4 dmg pkg mpkg iso img xip sparseimage sparsebundle vmdk vdi qcow2 ipa apk");
        put(CODE, "swift m mm h c cc cpp hpp js mjs ts tsx jsx py rb go rs java kt kts php cs json yaml yml toml xml html css scss sql sh zsh lock map wasm o a class jar pyc xcodeproj xcworkspace xcassets");
        put(SYSTEM, "db sqlite sqlite3 sqlite-wal sqlite-shm plist log cache tmp dat bin idx vmem swap core asl tracev3");
        t
    })
}

const PACKAGES: &[&str] = &[
    "app", "framework", "bundle", "plugin", "appex", "kext", "photoslibrary", "fcpbundle",
    "logicx", "band", "xcodeproj", "xcworkspace", "sparsebundle", "rtfd", "pages", "numbers",
    "key", "musiclibrary", "tvlibrary", "imovielibrary", "lrlibrary", "xcarchive", "playground",
];

/// The extension after the last dot, or None for dotfiles and names without one.
#[inline]
pub fn extension(name: &[u8]) -> Option<&[u8]> {
    let dot = name.iter().rposition(|&b| b == b'.')?;
    if dot == 0 {
        return None;
    }
    Some(&name[dot + 1..])
}

/// Lower-cases an ASCII extension into `buf`; None when it is too long or not ASCII
/// (no known extension is either).
#[inline]
fn lower<'a>(ext: &[u8], buf: &'a mut [u8; 16]) -> Option<&'a [u8]> {
    if ext.len() > buf.len() || !ext.is_ascii() {
        return None;
    }
    for (d, s) in buf.iter_mut().zip(ext) {
        *d = s.to_ascii_lowercase();
    }
    Some(&buf[..ext.len()])
}

pub fn of_name(name: &[u8]) -> u8 {
    let mut buf = [0u8; 16];
    extension(name)
        .and_then(|e| lower(e, &mut buf))
        .and_then(|e| table().get(e).copied())
        .unwrap_or(OTHER)
}

/// Directory-like bundles that the Finder shows as one item.
pub fn is_package(name: &[u8]) -> bool {
    let mut buf = [0u8; 16];
    match extension(name).and_then(|e| lower(e, &mut buf)) {
        Some(e) => PACKAGES.iter().any(|p| p.as_bytes() == e),
        None => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn categories() {
        assert_eq!(of_name(b"Movie.MOV"), VIDEO);
        assert_eq!(of_name(b".zshrc"), OTHER);
        assert_eq!(of_name(b"noext"), OTHER);
        assert_eq!(of_name(b"a.sqlite-wal"), SYSTEM);
        assert!(is_package(b"Xcode.app"));
        assert!(!is_package(b".app"));
        assert!(!is_package(b"folder"));
    }
}
