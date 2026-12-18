import Darwin
import Foundation

/// Publish complete Markdown files without replacing notes created by the user or another process.
enum ObsidianFileWriter {
    static func openAttachmentDirectory(in directory: Int32) throws -> Int32 {
        guard mkdirat(directory, "附件", 0o755) == 0 || errno == EEXIST else {
            throw ObsidianCollectionError.cannotWrite
        }
        let attachments = openat(directory, "附件", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard attachments >= 0 else { throw ObsidianCollectionError.invalidFolder }
        return attachments
    }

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

    static func publish(_ data: Data, title: String, fallbackTitle: String, in directory: Int32) throws -> String {
        let temporary = ".nexus-\(UUID()).tmp"
        try writeNew(data, in: directory, name: temporary)
        defer { unlinkat(directory, temporary, 0) }
        let stem = ObsidianMarkdown.fileStem(title, fallback: fallbackTitle)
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
