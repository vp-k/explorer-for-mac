import Darwin
import Foundation
import XCTest
@testable import ExplorerCore

final class SymlinkRegressionTests: TemporaryDirectoryTestCase {
    @discardableResult
    private func link(_ path: String, to destination: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.createSymbolicLink(atPath: url.path, withDestinationPath: destination)
        return url
    }

    private func assertLink(_ url: URL, to destination: String,
                            file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: url.path), destination, file: file, line: line)
    }

    func testBrokenAndCyclicLinksRemainVisibleWithEntryMetadata() throws {
        let broken = try link("broken", to: "missing")
        let cycle = try link(".cycle", to: ".cycle")
        try file("ordinary", "safe")
        for url in [broken, cycle] {
            let item = try FileItem.load(url)
            XCTAssertEqual(item.id, url.standardizedFileURL)
            XCTAssertTrue(item.isSymlink)
            XCTAssertFalse(item.isNavigable)
            XCTAssertFalse(item.isPackage)
            XCTAssertNotNil(item.size)
            XCTAssertNotNil(item.dateModified)
        }
        XCTAssertEqual(Set(try DirectoryLister.contents(of: root, showHidden: true).map(\.name)),
                       ["broken", ".cycle", "ordinary"])
        XCTAssertEqual(Set(try DirectoryLister.contents(of: root, showHidden: false).map(\.name)),
                       ["broken", "ordinary"])
        XCTAssertThrowsError(try FileItem.load(root.appendingPathComponent("absent")))
        XCTAssertThrowsError(try DirectoryLister.contents(of: root.appendingPathComponent("absent"), showHidden: true))
    }

    func testInaccessibleTargetFallsBackWithoutHidingOtherEntries() throws {
        let locked = try folder("locked")
        let target = try file("locked/secret", "keep")
        let alias = try link("alias", to: target.path)
        try file("visible")
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        // Root or an ACL can bypass mode bits: do not claim the denial was exercised.
        guard (try? target.resourceValues(forKeys: [.fileSizeKey])) == nil else {
            throw XCTSkip("This account/filesystem bypasses the target permission denial")
        }
        let item = try FileItem.load(alias)
        XCTAssertTrue(item.isSymlink)
        XCTAssertFalse(item.isNavigable)
        XCTAssertEqual(item.url.path, alias.path)
        let names = Set(try DirectoryLister.contents(of: root, showHidden: true).map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["alias", "visible"]))
        XCTAssertThrowsError(try DirectoryLister.contents(of: locked, showHidden: true))
    }

    func testDirectoryNavigationKeepsLogicalPathAndHistory() throws {
        let target = try folder("physical")
        try file("physical/child")
        try folder("physical/sub")
        let alias = try link("logical", to: target.path)
        XCTAssertTrue(try FileItem.load(alias).isNavigable)
        XCTAssertEqual(AddressResolver.resolve(alias.path, relativeTo: root)?.path, alias.path)
        let children = try DirectoryLister.contents(of: alias, showHidden: true)
        XCTAssertEqual(Set(children.map(\.name)), ["child", "sub"])
        XCTAssertTrue(children.allSatisfy { $0.url.deletingLastPathComponent().path == alias.path })
        let sub = alias.appendingPathComponent("sub")
        var history = NavigationHistory(start: root)
        history.visit(alias)
        history.visit(sub)
        XCTAssertEqual(AddressResolver.parent(of: sub)?.path, alias.path)
        XCTAssertEqual(AddressResolver.breadcrumbs(for: sub).last?.url.path, sub.path)
        XCTAssertEqual(history.goBack()?.path, alias.path)
        XCTAssertEqual(history.goForward()?.path, sub.path)
    }

    func testFileAndPackageLinksUseTargetKindButKeepTheirOwnNames() throws {
        let target = try file("data", "12345")
        let alias = try link("alias.txt", to: target.path)
        let item = try FileItem.load(alias)
        XCTAssertTrue(item.isSymlink)
        XCTAssertEqual(item.name, "alias.txt")
        XCTAssertEqual(item.size, 5)
        let package = try folder("Example.app")
        let packageLink = try link("application", to: package.path)
        XCTAssertTrue(try FileItem.load(packageLink).isPackage)
        XCTAssertFalse(try FileItem.load(packageLink).isNavigable)
    }

    func testReplaceDistinctLinksToSameTargetAndUndoRedo() throws {
        let target = try file("target", "untouched")
        for moving in [false, true] {
            let prefix = moving ? "move" : "copy"
            let source = try link("\(prefix)/source/item", to: target.path)
            let displaced = try link("\(prefix)/destination/item", to: target.path)
            let result = try FileOperations.transfer([source], to: displaced.deletingLastPathComponent(),
                                                     moving: moving, conflict: { _ in .replace })
            remember(result.record)
            XCTAssertEqual(result.resultURLs, [displaced])
            XCTAssertFalse(exists(displaced.deletingLastPathComponent().appendingPathComponent("item (2)")))
            try assertLink(displaced, to: target.path)
            let redo = try undo(result)
            try assertLink(source, to: target.path)
            try assertLink(displaced, to: target.path)
            let undoAgain = try XCTUnwrap(remember(FileOperations.undo(redo)))
            try assertLink(displaced, to: target.path)
            XCTAssertEqual(exists(source), !moving)
            remember(try FileOperations.undo(undoAgain))
        }
        XCTAssertEqual(try text(target), "untouched")
    }

    func testReplaceLinkWithItsTargetDoesNotTreatThemAsOneEntry() throws {
        let source = try file("source/item", "keep")
        let target = try link("destination/item", to: source.path)
        let result = try FileOperations.copy([source], to: target.deletingLastPathComponent(), conflict: .replace)
        remember(result.record)
        XCTAssertFalse(try FileItem.load(target).isSymlink)
        XCTAssertEqual(try text(source), "keep")
        _ = try undo(result)
        try assertLink(target, to: source.path)
    }

    func testBrokenRelativeLinksCopyMoveRenameAndUndoPreserveLinkText() throws {
        for moving in [false, true] {
            let prefix = moving ? "move" : "copy"
            let source = try link("\(prefix)/source/link", to: "../missing")
            let destination = try folder("\(prefix)/destination")
            let result = try FileOperations.transfer([source], to: destination, moving: moving,
                                                     conflict: { _ in .replace })
            let transferred = try resultURL(result)
            try assertLink(transferred, to: "../missing")
            let renamed = try FileOperations.rename(transferred, to: "renamed")
            try assertLink(try resultURL(renamed), to: "../missing")
            _ = try undo(renamed)
            try assertLink(transferred, to: "../missing")
            _ = try undo(result)
            try assertLink(source, to: "../missing")
            XCTAssertFalse(exists(transferred))
        }
    }

    func testDirectoryLinkTransferDoesNotMergeOrModifyTarget() throws {
        let target = try folder("target")
        try file("target/keep", "safe")
        let source = try link("source/directory", to: target.path)
        let destination = try folder("destination")
        let copied = try FileOperations.copy([source], to: destination, conflict: .replace)
        let output = try resultURL(copied)
        try assertLink(output, to: target.path)
        _ = try undo(copied)
        XCTAssertEqual(try text(target.appendingPathComponent("keep")), "safe")
        XCTAssertFalse(exists(output))
        // A link is movable into its target: it is not a recursive directory transfer.
        let moved = try FileOperations.move([source], to: target, conflict: .replace)
        try assertLink(try resultURL(moved), to: target.path)
        _ = try undo(moved)
        try assertLink(source, to: target.path)
    }

    func testSameParentThroughDirectoryAliasStillSkipsMoveAndNamesCopy() throws {
        let source = try file("physical/item", "safe")
        let alias = try link("logical", to: source.deletingLastPathComponent().path)
        let moved = try FileOperations.move([source], to: alias, conflict: .replace)
        XCTAssertEqual(moved.skipped, [source])
        XCTAssertNil(moved.record)
        let copied = try FileOperations.copy([source], to: alias, conflict: .replace)
        XCTAssertEqual(try resultURL(copied).lastPathComponent, "item - 복사본")
        _ = try undo(copied)
        XCTAssertEqual(try text(source), "safe")
    }

    func testTargetMetadataErrorFallsBackOnlyForLinks() throws {
        let target = try file("target", "safe")
        let alias = try link("alias", to: target.path)
        let attributes = try manager.attributesOfItem(atPath: alias.path)
        let item = try FileItem.load(alias) { _ in throw CocoaError(.fileReadNoPermission) }
        XCTAssertTrue(item.isSymlink)
        XCTAssertEqual(item.url, alias.standardizedFileURL)
        XCTAssertFalse(item.isNavigable)
        XCTAssertEqual(item.size, (attributes[.size] as? NSNumber)?.int64Value)
        XCTAssertEqual(item.dateModified, attributes[.modificationDate] as? Date)
        XCTAssertThrowsError(try FileItem.load(target) { _ in throw CocoaError(.fileReadNoPermission) })
    }

    func testEntryFailureAfterEnumerationDoesNotDiscardOtherEntries() throws {
        try file("good")
        try file("vanishing")
        var visited = Set<String>()
        let items = try DirectoryLister.contents(of: root, showHidden: true) { url in
            visited.insert(url.lastPathComponent)
            if url.lastPathComponent == "vanishing" {
                try self.manager.removeItem(at: url)
            }
            return try FileItem.load(url)
        }
        XCTAssertEqual(visited, ["good", "vanishing"])
        XCTAssertEqual(items.map(\.name), ["good"])
    }

    func testDirectoryLinkConflictReplacesEntryWithoutMergingTargets() throws {
        let first = try folder("first")
        let second = try folder("second")
        try file("first/a", "first")
        try file("second/b", "second")
        let source = try link("source/item", to: first.path)
        let output = try link("destination/item", to: second.path)
        let result = try FileOperations.copy([source], to: output.deletingLastPathComponent(), conflict: .replace)
        remember(result.record)
        try assertLink(output, to: first.path)
        XCTAssertEqual(try names(in: first), ["a"])
        XCTAssertEqual(try names(in: second), ["b"])
        _ = try undo(result)
        try assertLink(output, to: second.path)
        try assertLink(source, to: first.path)
    }

    func testProgressTransfersAlsoPreserveBrokenRelativeLinks() throws {
        for moving in [false, true] {
            let source = try link("\(moving)/source/link", to: "../missing")
            let destination = try folder("\(moving)/destination")
            let progress = OperationProgress { _ in }
            let result = try FileOperations.transfer([source], to: destination, moving: moving,
                                                     conflict: { _ in .replace }, progress: progress)
            try assertLink(try resultURL(result), to: "../missing")
            _ = try undo(result)
            try assertLink(source, to: "../missing")
        }
    }

    func testRenameRejectsAnotherLinkToSameTarget() throws {
        let target = try file("target", "safe")
        let source = try link("first", to: target.path)
        let other = try link("second", to: target.path)
        assertOperationError(.alreadyExists(other.path)) {
            _ = try FileOperations.rename(source, to: "second")
        }
        try assertLink(source, to: target.path)
        try assertLink(other, to: target.path)
    }

    func testCaseOnlyRenameRejectsDistinctLinksOnCaseSensitiveVolume() throws {
        let values = try root.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        guard values.volumeSupportsCaseSensitiveNames == true else {
            throw XCTSkip("Requires a case-sensitive volume with two case-distinct entries")
        }
        let target = try file("target", "safe")
        let source = try link("link", to: target.path)
        let other = try link("LINK", to: target.path)
        assertOperationError(.alreadyExists(other.path)) {
            _ = try FileOperations.rename(source, to: "LINK")
        }
        try assertLink(source, to: target.path)
        try assertLink(other, to: target.path)
    }

    func testRenameAndDeleteOnlyAffectLinkAndTrashCanBeUndone() throws {
        let target = try file("target", "safe")
        let source = try link("link", to: target.path)
        let renamed = try FileOperations.rename(source, to: "LINK")
        try assertLink(try resultURL(renamed), to: target.path)
        _ = try undo(renamed)
        try assertLink(source, to: target.path)
        let trashed = try FileOperations.trash([source])
        remember(trashed.record)
        XCTAssertFalse(exists(source))
        _ = try undo(trashed)
        try assertLink(source, to: target.path)
        try FileOperations.deletePermanently([source])
        XCTAssertFalse(exists(source))
        XCTAssertEqual(try text(target), "safe")
    }
}
