import Foundation
import UniformTypeIdentifiers

/// 목록에 표시되는 파일/폴더 한 항목.
public struct FileItem: Hashable, Identifiable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    /// .app 같은 번들. 탐색기에서는 파일처럼 취급한다(더블클릭 시 실행).
    public let isPackage: Bool
    public let isHidden: Bool
    public let isSymlink: Bool
    /// 파일 크기(바이트). 폴더는 nil.
    public let size: Int64?
    public let dateModified: Date?
    public let dateCreated: Date?
    /// "파일 폴더", "PNG 파일", "텍스트 문서" 같은 Windows 식 형식 설명.
    public let typeDescription: String
    /// 소문자 확장자, 없으면 "".
    public let fileExtension: String

    public init(url: URL, name: String, isDirectory: Bool, isPackage: Bool, isHidden: Bool,
                isSymlink: Bool, size: Int64?, dateModified: Date?, dateCreated: Date?,
                typeDescription: String, fileExtension: String) {
        self.url = url; self.name = name; self.isDirectory = isDirectory; self.isPackage = isPackage
        self.isHidden = isHidden; self.isSymlink = isSymlink; self.size = size
        self.dateModified = dateModified; self.dateCreated = dateCreated
        self.typeDescription = typeDescription; self.fileExtension = fileExtension
    }

    /// 폴더처럼 들어갈 수 있는 항목인가 (디렉터리이면서 패키지가 아님).
    public var isNavigable: Bool { isDirectory && !isPackage }

    /// 디스크에서 메타데이터를 읽어 만든다. 심볼릭 링크는 대상의 종류를 따른다.
    public static func load(_ url: URL) throws -> FileItem {
        try load(url) { target in
            try target.resourceValues(forKeys: [
                .isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey,
                .creationDateKey, .contentTypeKey
            ])
        }
    }

    // Exercise target metadata errors independently of Foundation's partial-value fallback.
    static func load(_ url: URL, readTargetValues: (URL) throws -> URLResourceValues) throws -> FileItem {
        let url = url.standardizedFileURL
        // Read the entry without following the final link, even when its target is unavailable.
        let own = try FileManager.default.attributesOfItem(atPath: url.path)
        let isSymlink = own[.type] as? FileAttributeType == .typeSymbolicLink
        let hidden = (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == true
        let target = isSymlink ? url.resolvingSymlinksInPath() : url
        let values: URLResourceValues
        do {
            values = try readTargetValues(target)
        } catch {
            guard isSymlink else { throw error }
            // A broken, cyclic or inaccessible target must not hide the link itself.
            values = URLResourceValues()
        }
        let directory = values.isDirectory == true
        let package = values.isPackage == true
        let ext = url.pathExtension.lowercased()
        let type = values.contentType ?? UTType(filenameExtension: ext)
        return FileItem(
            url: url, name: url.lastPathComponent, isDirectory: directory, isPackage: package,
            isHidden: hidden || url.lastPathComponent.hasPrefix("."),
            isSymlink: isSymlink,
            size: directory ? nil : (values.fileSize.map(Int64.init) ?? (own[.size] as? NSNumber)?.int64Value),
            dateModified: values.contentModificationDate ?? own[.modificationDate] as? Date,
            dateCreated: values.creationDate ?? own[.creationDate] as? Date,
            typeDescription: directory && !package ? CL("파일 폴더") : (type?.localizedDescription ?? CL("파일")),
            fileExtension: ext
        )
    }
}

public enum DirectoryLister {
    /// 폴더의 직속 항목. showHidden=false 면 숨김(점 파일, hidden 플래그) 제외.
    public static func contents(of url: URL, showHidden: Bool) throws -> [FileItem] {
        try contents(of: url, showHidden: showHidden, loadItem: FileItem.load)
    }

    // Injection permits deterministic coverage of an entry disappearing after enumeration.
    static func contents(of url: URL, showHidden: Bool,
                         loadItem: (URL) throws -> FileItem) throws -> [FileItem] {
        let logical = url.standardizedFileURL
        // Foundation enumeration can reject a final directory symlink with ENOTDIR.
        // Resolve for I/O only; preserve the user's logical path in every returned entry.
        let urls = try FileManager.default.contentsOfDirectory(
            at: logical.resolvingSymlinksInPath(),
            includingPropertiesForKeys: [.isHiddenKey, .isDirectoryKey],
            options: showHidden ? [] : [.skipsHiddenFiles]
        )
        // Entries may disappear or become unreadable after enumeration. The directory read
        // above still throws; a single entry failure must not discard the remaining list.
        return urls.compactMap {
            try? loadItem(logical.appendingPathComponent($0.lastPathComponent))
        }.filter { showHidden || !$0.isHidden }
    }
}
