import Foundation

/// A Claude skill that describes how you write (e.g. "my-voice"), used as
/// a style guide by Make Professional and Write as Email when switched on.
///
/// H2T's CLI runs have tools turned off, so the skill can't be invoked; its
/// SKILL.md and reference files are read from disk on each run instead, which
/// keeps them in step with edits to the skill.
enum VoiceGuide {
    static let enabledKey = "voiceSkillEnabled"
    static let nameKey = "voiceSkillName"
    static let defaultName = "my-voice"
    /// About 7k tokens. Longer guides are cut, never sent whole.
    static let maximumLength = 28_000

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var skillName: String {
        let stored = UserDefaults.standard.string(forKey: nameKey) ?? ""
        return stored.isEmpty ? defaultName : stored
    }

    /// Where skills live: Claude Code's own, Claude Code plugins, and the
    /// skills the Claude app syncs for its sessions.
    static func defaultRoots(home: String = NSHomeDirectory()) -> [URL] {
        [
            "\(home)/.claude/skills",
            "\(home)/.claude/plugins",
            "\(home)/Library/Application Support/Claude/local-agent-mode-sessions/skills-plugin",
        ].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// The newest `<name>/SKILL.md` under the roots, or nil. Deleted skills in
    /// a `.trash` folder don't count.
    static func locate(_ name: String, roots: [URL] = defaultRoots()) -> URL? {
        let fm = FileManager.default
        var found: [(url: URL, modified: Date)] = []
        for root in roots {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                                             options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in walker {
                // Skill folders sit a few levels down; don't walk whole plugin trees.
                if walker.level > 6 { walker.skipDescendants(); continue }
                guard url.lastPathComponent == name else { continue }
                walker.skipDescendants()
                let skill = url.appendingPathComponent("SKILL.md")
                guard fm.fileExists(atPath: skill.path) else { continue }
                let modified = (try? skill.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                found.append((url, modified))
            }
        }
        return found.max { $0.modified < $1.modified }?.url
    }

    /// SKILL.md without its front matter, then every Markdown file in
    /// `references/`, capped at `maximumLength`.
    static func load(from folder: URL) -> String? {
        guard let skill = try? String(contentsOf: folder.appendingPathComponent("SKILL.md"), encoding: .utf8)
        else { return nil }
        var parts = [stripFrontMatter(skill)]
        let references = folder.appendingPathComponent("references", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: references, includingPropertiesForKeys: nil)) ?? []
        for file in files.filter({ $0.pathExtension == "md" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if let text = try? String(contentsOf: file, encoding: .utf8) {
                parts.append("Reference: \(file.lastPathComponent)\n\n\(text)")
            }
        }
        let guide = parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !guide.isEmpty else { return nil }
        return guide.count > maximumLength ? String(guide.prefix(maximumLength)) : guide
    }

    private static var located: (name: String, folder: URL)?

    /// The guide to send, or nil when switched off or the skill isn't there.
    /// The folder is found once; the files are read fresh every time.
    static func current() -> String? {
        guard isEnabled, let folder = folder() else { return nil }
        return load(from: folder)
    }

    /// Whether the skill can be found, for the menu.
    static func folder() -> URL? {
        let name = skillName
        if let located, located.name == name,
           FileManager.default.fileExists(atPath: located.folder.appendingPathComponent("SKILL.md").path) {
            return located.folder
        }
        located = locate(name).map { (name, $0) }
        return located?.folder
    }

    static func stripFrontMatter(_ text: String) -> String {
        guard text.hasPrefix("---") else { return text }
        let lines = text.components(separatedBy: "\n")
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { return text }
        return lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
