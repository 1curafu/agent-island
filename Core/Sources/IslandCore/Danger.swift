import Foundation

/// Why a request has to be held to be allowed.
///
/// Judged by the command or the file names that are shown, never by what the agent says about them. This is a help for
/// the eye and no guarantee: what a script does inside is not looked at.
public struct Danger: Sendable, Equatable {
    /// The worst first.
    public enum Reason: Int, Sendable, CaseIterable {
        case wipesDisk, deletes, discards, runsUnseen, administrator, publishes, specialFile, rights, unknownProgram
    }

    public let reason: Reason
    /// What in the headline makes it dangerous; all of it when the place is not known.
    public let parts: [Range<String.Index>]
    /// The words that were found, for when they are out of sight. At most 60 characters.
    public let excerpt: String
    /// Found among the files of a patch, so the headline does not show it.
    public let isInBody: Bool
}

extension Danger.Reason {
    /// Shown in place of the agent's explanation.
    public var warning: String {
        switch self {
        case .deletes: "Deletes for good, past the Trash"
        case .discards: "Throws away changes that are not committed"
        case .publishes: "Sends commits to the server"
        case .administrator: "Runs with administrator rights"
        case .rights: "Changes who may open or run files"
        case .wipesDisk: "Can wipe a disk"
        case .runsUnseen: "Runs a script nobody has looked at"
        case .unknownProgram: "Hides which program runs"
        case .specialFile: "Changes a file that runs by itself or gives agents more rights"
        }
    }
}

extension Danger {
    /// - Parameters:
    ///   - headline: the command as the panel shows it
    ///   - positions: where bytes of the command are found in the headline
    init?(command: String, in folder: String?, headline: String, positions: ([Int]) -> [Int]) {
        // Nobody can write a sign that we use for something unknown.
        let bytes = command.utf8.map { ShellWord.Unknown.contains($0) ? ShellWord.Unknown.replacement : $0 }
        var search = DangerSearch(folder: folder)
        search.look(at: bytes)
        guard let worst = search.found.min(by: { $0.reason.rawValue < $1.reason.rawValue }) else { return nil }

        reason = worst.reason
        isInBody = false
        excerpt = worst.ranges.merged(in: bytes).map { String(decoding: bytes[$0], as: UTF8.self).visibleLine }
            .joined(separator: " … ").shortened(keepingEnd: false)

        // Nobody looks at more of them, and drawing thousands would take its time.
        let ranges = (worst.ranges + search.found.prefix(50).flatMap(\.ranges)).merged(in: bytes)
        let ends = positions(ranges.flatMap { [$0.lowerBound, $0.upperBound] })
        let start = headline.utf8.startIndex
        parts = stride(from: 0, to: ends.count, by: 2).map {
            headline.utf8.index(start, offsetBy: ends[$0])..<headline.utf8.index(start, offsetBy: ends[$0 + 1])
        }
    }

    init?(editing files: [String], isPatch: Bool, in folder: String?, headline: String) {
        guard let file = files.first(where: { SpecialFiles.contain($0, from: [folder]) }) else { return nil }
        reason = .specialFile
        isInBody = isPatch
        parts = [headline.startIndex..<headline.endIndex]
        excerpt = file.visibleLine.shortened(keepingEnd: true)
    }

    /// A command that is not even text.
    init(unreadable headline: String) {
        reason = .unknownProgram
        isInBody = false
        parts = [headline.startIndex..<headline.endIndex]
        excerpt = headline.shortened(keepingEnd: false)
    }

    /// The files a patch in the format of Codex changes.
    static func files(ofPatch patch: String) -> [String] {
        patch.split(whereSeparator: \.isNewline).compactMap { line in
            let line = line.drop(while: \.isWhitespace)
            for mark in ["*** Update File: ", "*** Add File: ", "*** Delete File: ", "*** Move to: "] where line.hasPrefix(mark) {
                return line.dropFirst(mark.count).trimmingCharacters(in: .whitespaces)
            }
            return nil
        }
    }
}

private extension String {
    func shortened(keepingEnd: Bool) -> String {
        guard count > 60 else { return self }
        return keepingEnd ? "…" + suffix(59) : prefix(59) + "…"
    }
}

private extension [Range<Int>] {
    /// In order, and as one where only blanks are between them.
    func merged(in bytes: [UInt8]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for range in sorted(by: { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }) {
            if let last = result.last, last.upperBound >= range.lowerBound || bytes[last.upperBound..<range.lowerBound].allSatisfy(\.isBlank) {
                result[result.count - 1] = last.lowerBound..<Swift.max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        return result
    }
}

private extension UInt8 {
    var isBlank: Bool { self == 32 || self == 9 || self == 10 }
}

// MARK: Files

/// Files that run by themselves later, or give an agent more rights.
enum SpecialFiles {
    private static let names: Set<String> = [
        ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".bashrc", ".bash_profile", ".profile", ".envrc", ".gitconfig", ".mcp.json", ".claude.json",
    ]
    /// With everything in them, wherever they are.
    private static let folders = [
        ".ssh", ".config/fish", ".config/git", ".git/hooks", ".husky", ".claude/hooks", ".gemini", "library/launchagents", "library/launchdaemons",
        "application support/agentisland",
    ].map { $0.split(separator: "/").map(String.init) }
    private static let files = [".git/config", ".codex/config.toml", ".codex/hooks.json", ".agents/hooks.json"]

    /// - Parameter folders: where a path may start that does not start at the root.
    static func contain(_ path: String, from starts: [String?]) -> Bool {
        starts.contains { isSpecial(resolve(path, from: $0)) }
    }

    /// Without regard to case, like the disk of nearly every Mac.
    static func resolve(_ path: String, from folder: String?) -> [String] {
        var full = path
        if path == "~" || path.hasPrefix("~/") {
            full = NSHomeDirectory() + path.dropFirst()
        } else if !path.hasPrefix("/"), let folder {
            full = folder + "/" + path
        }
        var parts: [String] = []
        for part in full.split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part.lowercased()) }
        }
        return parts
    }

    private static func isSpecial(_ parts: [String]) -> Bool {
        guard let name = parts.last else { return false }
        if names.contains(name) || parts.first == "etc" || parts.starts(with: ["private", "etc"]) { return true }
        if parts.count > 1 {
            let parent = parts[parts.count - 2]
            if files.contains(parent + "/" + name) || parent == ".claude" && name.hasPrefix("settings") && name.hasSuffix(".json") { return true }
        }
        return folders.contains { folder in
            parts.indices.contains { parts[$0...].starts(with: folder) }
        }
    }
}

// MARK: Commands

private struct DangerSearch {
    private(set) var found: [(reason: Danger.Reason, ranges: [Range<Int>])] = []

    /// What each variable may hold. `nil` stands for a value that is not known.
    private var variables: [String: [ShellWord?]] = [:]
    /// Where a path may start: the agent's folder and those the command changes to.
    private var folders: [String?]
    /// Commands tried so far. A few hundred bytes can stand for a great many.
    private var steps = 0
    /// How many bytes variables may still put into words, for the same reason.
    private var budget = 1_000_000
    /// Helpers within helpers.
    private var depth = 0

    init(folder: String?) {
        folders = [folder]
        for (name, value) in [("HOME", "~"), ("PWD", folder ?? "."), ("SHELL", "/bin/zsh")] {
            var word = ShellWord()
            word.bytes = Array(value.utf8)
            word.places = word.bytes.map { _ in 0 }
            variables[name] = [word]
        }
    }

    /// - Parameter places: where each byte stands in the command the panel shows; `nil` when this is that command.
    mutating func look(at bytes: [UInt8], places: [Int]? = nil, level: Int = 0, input: ShellCommand.Input = .none) {
        var parser = ShellParser(bytes, places: places, level: level)
        parser.parse()
        for command in parser.commands { look(at: command, level: level) }
        // What cannot be read is not harmless for that.
        if !parser.isUnderstood || steps > 20_000 { search(bytes, places: places, isCode: false) }
    }

    private mutating func look(at command: ShellCommand, level: Int) {
        for (name, value) in command.assignments {
            // More of them than this nobody follows.
            guard variables[name, default: []].count < 16 else { continue }
            let known = value.map { resolve($0, choice: 0).first ?? ShellWord() }
            variables[name, default: []].append(known)
        }
        let words = command.words + command.targets
        let choices = words.flatMap(\.variables).compactMap { $0.name.flatMap { variables[$0]?.count } }.max() ?? 1
        for choice in 0..<choices where steps <= 20_000 {
            steps += 1
            var words: [ShellWord] = [], targets: [ShellWord] = []
            for word in command.words { words += resolve(word, choice: choice) }
            for word in command.targets { targets += resolve(word, choice: choice) }
            run(words, input: command.input, level: level)
            targets.forEach { write(to: $0) }
        }
    }

    /// Puts the values of variables in their place. Like in a shell, one without quotes can become several words or none.
    private mutating func resolve(_ word: ShellWord, choice: Int) -> [ShellWord] {
        guard word.variables.contains(where: { $0.name.map { variables[$0] != nil } ?? false }) else { return [word] }
        var result: [ShellWord] = []
        var current = word
        current.bytes = []
        current.places = []
        current.variables = []
        var isOpen = word.firstQuoted != nil
        var variable = word.variables.makeIterator()
        for (byte, place) in zip(word.bytes, word.places) {
            guard ShellWord.Unknown.contains(byte), let known = variable.next() else {
                current.bytes.append(byte)
                current.places.append(place)
                isOpen = true
                continue
            }
            guard let values = known.name.flatMap({ variables[$0] }), let value = values[min(choice, values.count - 1)],
                  value.bytes.count <= budget else {
                current.append(unknown: byte, isQuoted: known.isQuoted, at: place)
                isOpen = true
                continue
            }
            budget -= value.bytes.count
            var inner = value.variables.makeIterator()
            for (byte, place) in zip(value.bytes, value.places) {
                if byte.isBlank, !known.isQuoted {
                    if isOpen { result.append(current) }
                    (current.bytes, current.places, current.variables, isOpen) = ([], [], [], false)
                    continue
                }
                current.bytes.append(byte)
                current.places.append(place)
                if ShellWord.Unknown.contains(byte), let next = inner.next() { current.variables.append(.init(name: nil, isQuoted: next.isQuoted)) }
                isOpen = true
            }
        }
        if isOpen { result.append(current) }
        return result
    }

    private mutating func add(_ reason: Danger.Reason, _ words: ShellWord?...) { add(reason, words.compactMap { $0?.range }) }

    private mutating func add(_ reason: Danger.Reason, _ ranges: [Range<Int>]) {
        // Words that follow each other are one part.
        found.append((reason, ranges))
    }

    // MARK: Programs

    /// - Parameter words: a program and what it is given
    private mutating func run(_ words: [ShellWord], input: ShellCommand.Input, level: Int) {
        guard let program = words.first, !program.bytes.isEmpty else { return }
        guard depth < 20, let name = Self.name(of: program) else { return add(.unknownProgram, program) }
        depth += 1
        defer { depth -= 1 }
        let arguments = Array(words.dropFirst())
        /// The program and the options right after it.
        var withOptions: [Range<Int>] { [program.range] + arguments.prefix { $0.bytes.first == "-" }.map(\.range) }

        if let helper = Helper.all[name] {
            if name == "sudo" || name == "doas" || name == "su" { add(.administrator, program) }
            if name == "command", let option = arguments.first?.text, option.hasPrefix("-"), option.lowercased().contains("v") { return }
            var rest = helper.skip(in: arguments)
            if name == "env", let text = Self.value(of: "S", long: "split-string", in: arguments) {
                return look(at: text.bytes, places: text.places, level: level + 1)
            }
            if name == "su" { rest = Self.value(of: "c", long: "command", in: arguments).map { [$0] } ?? [] }
            if helper.takesText { return look(atText: rest, by: program, level: level) }
            return run(rest, input: helper.passesInput ? input : .none, level: level)
        }

        switch name {
        case "rm", "unlink", "shred":
            add(.deletes, withOptions)
        case "chmod", "chown":
            add(.rights, withOptions)
        case "dd":
            add(.wipesDisk, program)
        case _ where name.hasPrefix("mkfs") || name.hasPrefix("newfs"):
            add(.wipesDisk, program)
        case "diskutil":
            let verbs = ["erase", "partition", "zerodisk", "randomdisk", "reformat", "deletevolume", "deletecontainer"]
            if let verb = arguments.first(where: { word in verbs.contains { word.text.lowercased().contains($0) } }) {
                add(.wipesDisk, program, verb)
            }
        case "git":
            git(program, arguments)
        case "awk", "gawk", "mawk":
            for word in arguments where word.text.contains("system") { judge(word) }
        case "find", "gfind":
            if let option = arguments.first(where: { $0.text == "-delete" }) { add(.deletes, program, option) }
            var rest = arguments[...]
            while let index = rest.firstIndex(where: { ["-exec", "-execdir", "-ok", "-okdir"].contains($0.text) }) {
                let command = rest[(index + 1)...].prefix { ![";", "+"].contains($0.text) }
                run(command, level: level)
                rest = rest[command.endIndex...]
            }
        case "fd", "fdfind":
            if let index = arguments.firstIndex(where: { ["-x", "-X", "--exec", "--exec-batch"].contains($0.text) }) {
                run(arguments[(index + 1)...], level: level)
            }
        case "sh", "bash", "zsh", "dash", "ksh", "fish", "csh", "tcsh":
            shell(program, arguments, input: input, level: level)
        case "source", ".":
            if let file = arguments.first, file.bytes.contains(ShellWord.Unknown.process) { add(.runsUnseen, program, file) }
        case "ssh":
            let rest = Helper(short: "bBcDeEFiIJLlmoOpPQRSwW", long: []).skip(in: arguments).dropFirst()
            if rest.isEmpty { return read(input, by: program, level: level) }
            look(atText: Array(rest), by: program, level: level)
        case "trap":
            if let text = arguments.first(where: { $0.bytes.first != "-" }) { look(atText: [text], by: program, level: level) }
        case "alias":
            for word in arguments {
                if let value = word.assignment?.value { look(at: value.bytes, places: value.places, level: level + 1) }
            }
        case "export", "declare", "typeset", "local", "readonly":
            let command = ShellCommand(input: .none)
            command.assignments = arguments.compactMap(\.assignment).map { ($0.name, $0.value) }
            look(at: command, level: level)
        case "read", "mapfile", "readarray":
            for word in arguments where word.isKnown { variables[word.text, default: []].append(nil) }
        case "cd", "pushd":
            if let folder = arguments.first(where: { $0.bytes.first != "-" })?.text, folders.count < 8 {
                folders += folders.map { folder.hasPrefix("/") || folder.hasPrefix("~") ? folder : ($0.map { $0 + "/" } ?? "") + folder }
            }
        case "apply_patch":
            var texts = arguments.map(\.text)
            if case .text(let text) = input { texts.append(text.text) }
            if texts.flatMap(Danger.files(ofPatch:)).contains(where: { SpecialFiles.contain($0, from: folders) }) { add(.specialFile, program) }
        default:
            if let language = Language(name) { return code(language, program, arguments, input: input) }
        }
        writer(name, program, arguments)
    }

    private mutating func run(_ words: ArraySlice<ShellWord>, level: Int) { run(Array(words), input: .none, level: level) }

    /// - Returns: `nil` when it depends on something that is not known.
    private static func name(of word: ShellWord) -> String? {
        var name = word.bytes.lastIndex { $0 == "/" }.map { word.bytes[($0 + 1)...] } ?? word.bytes[...]
        // To zsh "=rm" is the path of rm.
        if name.first == "=" { name = name.dropFirst() }
        if name.contains(where: ShellWord.Unknown.contains) { return nil }
        if word.hasPattern, name.count > 1, name.contains(where: { $0 == "*" || $0 == "?" || $0 == "[" || $0 == "{" }) { return nil }
        return String(decoding: name, as: UTF8.self).lowercased()
    }

    /// "-c value", "-cvalue", "--long value" or "--long=value".
    private static func value(of letter: Character, long: String, in arguments: [ShellWord]) -> ShellWord? {
        for (index, word) in arguments.enumerated() where word.bytes.first == "-" {
            let text = word.text
            let next = index + 1 < arguments.count ? arguments[index + 1] : nil
            if text == "--" + long { return next }
            if text.hasPrefix("--") {
                if text.hasPrefix("--\(long)=") { return word.dropping(long.utf8.count + 3) }
                continue
            }
            guard let place = text.firstIndex(of: letter) else { continue }
            return text.index(after: place) == text.endIndex ? next : word.dropping(text[...place].utf8.count)
        }
        return nil
    }

    private mutating func git(_ program: ShellWord, _ arguments: [ShellWord]) {
        let rest = Helper(short: "Cc", long: ["git-dir", "work-tree", "namespace", "super-prefix", "config-env", "attr-source"]).skip(in: arguments)
        guard let verb = rest.first else { return }
        let options = rest.dropFirst()
        let verbAndOptions = [program.range, verb.range] + options.prefix { $0.bytes.first == "-" }.map(\.range)
        switch verb.text {
        case _ where !verb.isKnown:
            add(.unknownProgram, program, verb)
        case "push":
            add(.publishes, verbAndOptions)
        case "clean":
            add(.deletes, verbAndOptions)
        case "reset":
            // Git takes the start of an option for all of it.
            if let hard = options.first(where: { $0.bytes.count > 2 && "--hard".hasPrefix($0.text) }) { add(.discards, program, verb, hard) }
        case "config":
            let texts = options.map(\.text)
            let changes = [
                "set", "unset", "edit", "--unset", "--unset-all", "--add", "--replace-all", "--edit", "-e", "--remove-section", "--rename-section",
            ]
            let reads = texts.contains { $0.hasPrefix("--get") || ["--list", "-l", "get", "list"].contains($0) }
            if !reads, texts.contains(where: changes.contains) || texts.filter({ !$0.hasPrefix("-") }).count > 1 { add(.specialFile, program, verb) }
        default:
            break
        }
    }

    // MARK: Code

    private mutating func look(atText words: [ShellWord], by program: ShellWord, level: Int) {
        guard let first = words.first else { return }
        // "$(curl …)" as a whole: the script is not even here.
        if first.bytes.first(where: { !$0.isBlank }) == ShellWord.Unknown.output { return add(.runsUnseen, program, first) }
        var bytes = first.bytes, places = first.places
        for word in words.dropFirst() {
            bytes.append(32)
            places.append(places.last ?? word.range.lowerBound)
            bytes += word.bytes
            places += word.places
        }
        look(at: bytes, places: places, level: level + 1)
    }

    private mutating func shell(_ program: ShellWord, _ arguments: [ShellWord], input: ShellCommand.Input, level: Int) {
        var index = 0, hasText = false, readsInput = false
        while index < arguments.count, let sign = arguments[index].bytes.first, sign == "-" || sign == "+", arguments[index].bytes.count > 1 {
            let option = arguments[index].text
            index += 1
            if option == "--" { break }
            if option.hasPrefix("--") {
                if option == "--rcfile" || option == "--init-file" { index += 1 }
                continue
            }
            if sign == "-", option.contains("c") { hasText = true }
            if option.contains("s") { readsInput = true }
            if option.last == "o" || option.last == "O" { index += 1 }
        }
        if hasText { return look(atText: Array(arguments.dropFirst(index).prefix(1)), by: program, level: level) }
        guard !readsInput, index < arguments.count, !arguments[index].isInput else { return read(input, by: program, level: level) }
        if arguments[index].bytes.contains(ShellWord.Unknown.process) { add(.runsUnseen, program, arguments[index]) }
    }

    /// A shell takes its commands from here.
    private mutating func read(_ input: ShellCommand.Input, by program: ShellWord, level: Int) {
        switch input {
        case .none, .file:
            break
        case .text(let text):
            look(atText: [text], by: program, level: level)
        case .pipe(let source):
            add(.runsUnseen, program)
            // "echo 'rm x' | sh" can be read here after all.
            guard let source, let name = source.words.first.flatMap(Self.name) else { return }
            if name == "echo" || name == "printf" {
                look(atText: Array(source.words.dropFirst()), by: program, level: level)
            } else if name == "cat", case .text(let text) = source.input {
                look(atText: [text], by: program, level: level)
            }
        }
    }

    private mutating func code(_ language: Language, _ program: ShellWord, _ arguments: [ShellWord], input: ShellCommand.Input) {
        var index = 0, hasCode = false, changesFiles = false
        options: while index < arguments.count, arguments[index].bytes.first == "-", arguments[index].bytes.count > 1 {
            let word = arguments[index], option = word.text
            index += 1
            if option.hasPrefix("--") {
                if ["--eval", "--print", "--run"].contains(option), index < arguments.count {
                    hasCode = true
                    judge(arguments[index])
                    index += 1
                } else if ["--require", "--import", "--loader"].contains(option) {
                    index += 1
                }
                continue
            }
            for (position, letter) in option.enumerated().dropFirst() {
                let isLast = position == option.count - 1
                if letter == "i", language.changesFiles {
                    changesFiles = true
                    break
                }
                // "python3 -m json.tool" runs a module that is installed.
                if letter == "m", language.hasModules { return }
                if language.code.contains(letter) {
                    // "node -pe" wants its code after the last of them.
                    if !isLast, language.code.contains(option.last ?? " ") { continue }
                    hasCode = true
                    if isLast, index < arguments.count { judge(arguments[index]) } else { judge(word) }
                    index += isLast ? 1 : 0
                    break
                }
                if language.values.contains(letter) {
                    index += isLast ? 1 : 0
                    break
                }
            }
        }
        if changesFiles { arguments.dropFirst(index).forEach { write(to: $0) } }
        guard !hasCode else { return }
        if index < arguments.count, !arguments[index].isInput {
            if arguments[index].bytes.contains(ShellWord.Unknown.process) { add(.runsUnseen, program, arguments[index]) }
            return
        }
        switch input {
        case .none, .file: break
        case .text(let text): judge(text)
        case .pipe: add(.runsUnseen, program)
        }
    }

    /// Another language is not understood, but commands and names of files in it stand out.
    private mutating func judge(_ code: ShellWord) {
        search(code.bytes, places: code.places, isCode: true)
        let text = code.text
        let writes = text.contains("write") || ["'w", "\"w", "'a'", "\"a\""].contains(where: text.contains)
        guard writes else { return }
        let names = text.split { "\"'`()[], \n\t".contains($0) }
        if names.contains(where: { SpecialFiles.contain(String($0), from: folders) }) { add(.specialFile, code) }
    }

    /// Looks for dangerous words, whatever they mean there.
    private mutating func search(_ bytes: [UInt8], places: [Int]?, isCode: Bool) {
        var previous: (text: String, range: Range<Int>)?
        var git: Range<Int>?
        var index = 0
        while index < bytes.count {
            guard bytes[index].isNamePart || bytes[index] == "-" else {
                index += 1
                continue
            }
            let start = index
            while index < bytes.count, bytes[index].isNamePart || bytes[index] == "-" { index += 1 }
            guard index - start <= 24 else {
                previous = nil
                continue
            }
            let text = String(decoding: bytes[start..<index], as: UTF8.self).lowercased()
            let range = places.map { $0[start]..<max($0[start], $0[index - 1]) + 1 } ?? start..<index
            switch text {
            case "rm", "unlink", "shred", "rmtree", "rmsync", "unlinksync": add(.deletes, [range])
            case "-delete" where !isCode: add(.deletes, [range])
            case "sudo", "doas": add(.administrator, [range])
            case "chmod", "chown": add(.rights, [range])
            case "su" where !isCode: add(.administrator, [range])
            case "dd" where !isCode: add(.wipesDisk, [range])
            case "diskutil": add(.wipesDisk, [range])
            case _ where text.hasPrefix("mkfs") || text.hasPrefix("newfs"): add(.wipesDisk, [range])
            case "push" where previous?.text == "git": add(.publishes, [previous!.range, range])
            case "clean" where previous?.text == "git": add(.deletes, [previous!.range, range])
            case "reset" where previous?.text == "git": git = range
            case "--hard": if let git { add(.discards, [git, range]) }
            default: break
            }
            previous = (text, range)
            if found.count > 1000 { return }
        }
    }

    // MARK: Files

    private mutating func write(to word: ShellWord) {
        if SpecialFiles.contain(word.text, from: folders) { add(.specialFile, word) }
    }

    private mutating func writer(_ name: String, _ program: ShellWord, _ arguments: [ShellWord]) {
        let files = arguments.filter { $0.bytes.first != "-" }
        switch name {
        case "tee", "gtee":
            files.forEach { write(to: $0) }
        case "cp", "mv", "ln", "install", "rsync", "ditto", "gcp", "gmv", "ginstall":
            let folder = Self.value(of: "t", long: "target-directory", in: name == "rsync" ? [] : arguments)
            guard let target = folder ?? files.last else { return }
            write(to: target)
            let isFolder = folder != nil || files.count > 2 || target.text.hasSuffix("/") || ["~", ".", ".."].contains(target.text)
            for source in files where source.range != target.range {
                // What is moved is gone from where it was.
                if name == "mv" || name == "gmv" { write(to: source) }
                guard isFolder else { continue }
                let copy = target.text + "/" + (source.text.split(separator: "/").last ?? "")
                if SpecialFiles.contain(copy, from: folders) { add(.specialFile, source, target) }
            }
        case "sed", "gsed":
            let options = arguments.map(\.text).filter { $0.hasPrefix("-") }
            if options.contains(where: { $0.hasPrefix("--in-place") || !$0.hasPrefix("--") && $0.lowercased().contains("i") }) {
                files.forEach { write(to: $0) }
            }
        case "curl":
            if let file = Self.value(of: "o", long: "output", in: arguments) { write(to: file) }
        case "wget":
            if let file = Self.value(of: "O", long: "output-document", in: arguments) { write(to: file) }
        case "patch":
            if let file = files.first { write(to: file) }
        default:
            break
        }
    }
}

private extension ShellWord {
    /// "-" and its longer names.
    var isInput: Bool { ["-", "/dev/stdin", "/dev/fd/0"].contains(text) }

    func dropping(_ count: Int) -> ShellWord {
        var word = self
        let count = min(count, bytes.count)
        word.variables.removeFirst(bytes[..<count].count(where: Unknown.contains))
        word.bytes.removeFirst(count)
        word.places.removeFirst(count)
        return word
    }
}

/// A program that starts the one named after its own options.
private struct Helper {
    /// Options that are followed by a value.
    let short: String
    let long: Set<String>
    /// Words between the options and the program.
    var others = 0
    /// Puts its words together and gives them to a shell.
    var takesText = false
    /// The program can read what comes through a pipe.
    var passesInput = true

    static let all: [String: Helper] = {
        var all: [String: Helper] = [
            "env": .init(short: "uCPS", long: ["unset", "chdir", "split-string"]),
            "exec": .init(short: "a", long: []),
            "time": .init(short: "fo", long: ["format", "output"]),
            "nice": .init(short: "n", long: ["adjustment"]),
            "ionice": .init(short: "cnp", long: ["class", "classdata"]),
            "stdbuf": .init(short: "ioe", long: ["input", "output", "error"]),
            "timeout": .init(short: "sk", long: ["signal", "kill-after"], others: 1),
            "caffeinate": .init(short: "tw", long: []),
            "arch": .init(short: "de", long: ["arch"]),
            "xcrun": .init(short: "", long: ["sdk", "toolchain"]),
            "sandbox-exec": .init(short: "fnpD", long: []),
            "script": .init(short: "tTF", long: [], others: 1),
            "sudo": .init(short: "ugpCcrtTUDRh", long: [
                "user", "group", "host", "prompt", "chdir", "chroot", "close-from", "role", "type", "command-timeout", "other-user", "login-class",
            ]),
            "doas": .init(short: "Cau", long: []),
            "su": .init(short: "", long: [], takesText: true),
            "xargs": .init(
                short: "IJELnPRSsda", long: ["arg-file", "delimiter", "max-lines", "max-args", "max-procs", "max-chars", "process-slot-var"],
                passesInput: false
            ),
            "watch": .init(short: "n", long: ["interval"], takesText: true),
            "parallel": .init(short: "jIknNLsaSC", long: ["jobs", "arg-file", "delay", "timeout", "colsep"], takesText: true),
            "eval": .init(short: "", long: [], takesText: true),
        ]
        for name in ["command", "builtin", "nohup", "setsid", "noglob", "nocorrect", "unbuffer", "busybox", "-"] {
            all[name] = .init(short: "", long: [])
        }
        // As Homebrew calls them.
        for name in ["time", "nice", "stdbuf", "timeout", "env", "xargs"] { all["g" + name] = all[name] }
        return all
    }()

    func skip(in arguments: [ShellWord]) -> [ShellWord] {
        var index = 0
        while index < arguments.count {
            let word = arguments[index], text = word.text
            if text == "--" {
                index += 1
                break
            }
            if text.hasPrefix("--") {
                index += long.contains(String(text.dropFirst(2))) ? 2 : 1
            } else if text.hasPrefix("-") {
                let letters = text.dropFirst()
                if long.contains(String(letters)) {
                    index += 2
                } else if let value = letters.firstIndex(where: short.contains) {
                    // A value can be right behind its letter.
                    index += letters.index(after: value) == letters.endIndex ? 2 : 1
                } else {
                    index += 1
                }
            } else if word.assignment != nil {
                index += 1
            } else {
                break
            }
        }
        return Array(arguments.dropFirst(index + others))
    }
}

/// A program that runs code in another language.
private struct Language {
    /// Options with code.
    let code: String
    /// Options with another value.
    let values: String
    var hasModules = false
    var changesFiles = false

    init?(_ name: String) {
        // "python3.12" is python as well.
        switch String(name.reversed().drop { $0.isNumber || $0 == "." || $0 == "-" }.reversed()) {
        case "python", "pythonw", "pypy": (code, values, hasModules) = ("c", "WX", true)
        case "perl": (code, values, changesFiles) = ("eE", "IMmF", true)
        case "ruby": (code, values, changesFiles) = ("e", "rICEF", true)
        case "node", "bun", "deno": (code, values) = ("ep", "r")
        case "php": (code, values) = ("rBE", "dfcz")
        case "osascript": (code, values) = ("e", "ls")
        case "lua", "luajit", "rscript": (code, values) = ("e", "l")
        default: return nil
        }
    }
}
