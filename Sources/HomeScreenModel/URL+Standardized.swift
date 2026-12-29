import Foundation

extension URL {
    /// `standardizedFileURL`, without its work for an absolute file URL whose path has no `.`, `..` or empty component
    /// and is not under `/private` (which standardizing drops from a path that exists without it, `/private/var` to
    /// `/var`): a listing's own URLs, nearly always, are their own standardized form. Loupe, 2026-10-28: standardizing
    /// 50 000 listed photos took ~55 ms a pass, and a folder's playlist made three passes on the main thread.
    public var quicklyStandardized: URL {
        guard isFileURL, baseURL == nil else { return standardizedFileURL }
        let plain = withUnsafeFileSystemRepresentation { path -> Bool in
            // Hidden names are ordinary components. Only standalone dot components
            // need Foundation, which can probe the filesystem for every URL.
            guard let path, strncmp(path, "/private/", 9) != 0, strstr(path, "//") == nil else { return false }
            var cursor = path
            while let dot = strstr(cursor, "/.") {
                let end = dot[2] == 46 ? 3 : 2
                if dot[end] == 0 || dot[end] == 47 { return false }
                cursor = UnsafePointer(dot.advanced(by: end))
            }
            return true
        }
        return plain ? self : standardizedFileURL
    }
}
