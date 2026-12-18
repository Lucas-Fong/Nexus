import Darwin
import Foundation

/// Publish complete Markdown files without replacing notes created by the user or another process.
enum ObsidianFileWriter {
    static func writeNew(_ data: Data, in directory: Int32, name: String) throws {
        let descriptor = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw ObsidianCollectionError.cannotWrite }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try file.write(contentsOf: data)
            try file.close()
        } catch {
            unlinkat(directory, name, 0)
            throw ObsidianCollectionError.cannotWrite
        }
    }

    static func publish(_ data: Data, title: String, in directory: Int32) throws -> String {
        let temporary = ".nexus-\(UUID()).tmp"
        try writeNew(data, in: directory, name: temporary)
        defer { unlinkat(directory, temporary, 0) }
        let stem = ObsidianMarkdown.fileStem(title)
        var number = 1
        while true {
            let name = number == 1 ? "\(stem).md" : "\(stem) (\(number)).md"
            if renameatx_np(directory, temporary, directory, name, UInt32(RENAME_EXCL)) == 0 {
                return name
            }
            guard errno == EEXIST else { throw ObsidianCollectionError.cannotWrite }
            number += 1
        }
    }
}
