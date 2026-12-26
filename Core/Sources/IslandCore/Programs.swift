/// What the judge knows about programs, apart from those it looks at more closely itself.

/// Something a program does that cannot be taken back.
struct Act {
    let reason: Danger.Reason
    /// The words that say so, in this order, with nothing but options in between. A "*" at the end stands for any ending.
    let words: [String]
    /// It is harmless without one of these options.
    var options: [String] = []
    /// The word counts wherever it is.
    var isAnywhere = false

    static let all: [String: [Act]] = {
        func deletes(_ words: String..., with options: [String] = []) -> [Act] {
            words.map { Act(reason: .deletes, words: $0.split(separator: " ").map(String.init), options: options) }
        }
        func anywhere(_ words: String...) -> [Act] { words.map { Act(reason: .deletes, words: [$0], isAnywhere: true) } }
        func publishes(_ words: String..., with options: [String] = []) -> [Act] {
            words.map { Act(reason: .publishes, words: $0.split(separator: " ").map(String.init), options: options) }
        }
        let volumes = ["-v", "--volumes"]
        var all: [String: [Act]] = [
            "helm": deletes("uninstall", "delete", "del", "un"),
            "pulumi": deletes("destroy", "down", "stack rm"),
            "cdk": deletes("destroy"),
            "aws": deletes("s3 rm", "s3 rb", "* delete-*", "* batch-delete*", "* terminate-*") + deletes("s3 sync", with: ["--delete"]),
            "gcloud": anywhere("delete"),
            "az": anywhere("delete", "purge"),
            "gsutil": deletes("rm", "rb"),
            "prisma": deletes("migrate reset") + deletes("db push", with: ["--force-reset", "--accept-data-loss"]),
            "supabase": deletes("db reset", "projects delete", "branches delete", "functions delete", "storage rm") + deletes("stop", with: ["--no-backup"]),
            "sequelize": deletes("db:drop*"),
            "mix": deletes("ecto.drop", "ecto.reset"),
            "redis-cli": anywhere("flushall", "flushdb", "del", "unlink"),
            "vercel": anywhere("rm", "remove"),
            "wrangler": anywhere("delete"),
            "heroku": deletes("apps:destroy", "apps:delete", "pg:reset", "addons:destroy"),
            "firebase": anywhere("firestore:delete", "database:remove", "functions:delete", "apps:delete", "projects:delete"),
            "netlify": deletes("sites:delete", "blobs:delete"),
            "simctl": deletes("erase", "delete"),
            "security": deletes("delete-*"),
            "tmutil": deletes("delete*"),
            "defaults": deletes("delete", "delete-all"),
            "rclone": deletes("purge", "delete", "deletefile", "sync"),
            "restic": deletes("forget", "prune"),
            "borg": deletes("delete", "prune"),
            "twine": publishes("upload"),
            "gem": publishes("push"),
            "pod": publishes("trunk push"),
        ]
        for name in ["docker", "podman", "nerdctl"] {
            all[name] = deletes("volume rm", "volume remove", "volume prune", "system reset") + deletes("system prune", with: ["--volumes"])
                + deletes("compose down", "compose rm", "rm", "container rm", with: volumes)
                + publishes("push", "image push", "compose push") + publishes("build", "buildx build", with: ["--push"])
        }
        for name in ["docker-compose", "podman-compose"] { all[name] = deletes("down", "rm", with: volumes) + publishes("push") }
        for name in ["kubectl", "oc"] { all[name] = deletes("delete") }
        for name in ["terraform", "tofu", "terragrunt"] {
            all[name] = deletes("destroy", "state rm", "workspace delete") + deletes("apply", with: ["-destroy", "--destroy"])
        }
        for name in ["rails", "rake"] { all[name] = deletes("db:drop*", "db:reset", "db:schema:load") }
        for name in ["fly", "flyctl"] { all[name] = anywhere("destroy", "delete") }
        return all
    }()

    /// With which options a program only tells what it would do.
    static let trials: [String: Set<String>] = {
        let client: Set<String> = ["--dry-run=client", "--dry-run=server"]
        var all: [String: Set<String>] = [
            "aws": ["--dryrun"], "helm": client.union(["--dry-run"]), "kubectl": client, "oc": client, "rclone": ["--dry-run", "-n"],
            "restic": ["--dry-run", "-n"], "borg": ["--dry-run", "-n"], "wrangler": ["--dry-run"],
        ]
        for name in ["docker", "podman", "docker-compose", "podman-compose"] { all[name] = ["--dry-run"] }
        return all
    }()

    func isMeant(by word: String, at index: Int = 0) -> Bool {
        let wanted = words[index]
        return wanted.hasSuffix("*") ? word.hasPrefix(wanted.dropLast()) : word == wanted
    }

    /// Whether one of the options is there. "-v" can be one of several letters.
    func isComplete(with given: [String]) -> Bool {
        options.isEmpty || given.contains { given in
            options.contains { option in
                option == given || option.count == 2 && !given.hasPrefix("--") && given.contains(option.suffix(1))
            }
        }
    }
}

/// Which options of a program are followed by a value, for when it does not matter where they stand.
struct ValueOptions {
    var short = ""
    var long: Set<String> = []
    /// The start of a long name is enough, like for git.
    var takesStarts = false

    /// - Returns: the options and the other words, both without the values.
    func split(_ arguments: [ShellWord]) -> (options: [ShellWord], others: [ShellWord]) {
        var options: [ShellWord] = [], others: [ShellWord] = []
        var index = 0
        while index < arguments.count {
            let word = arguments[index], text = word.text
            index += 1
            if text == "--" {
                others += arguments[index...]
                break
            }
            guard text.hasPrefix("-"), text != "-" else {
                others.append(word)
                continue
            }
            options.append(word)
            if text.hasPrefix("--") {
                if takesValue(text.dropFirst(2)) { index += 1 }
            } else if let letter = text.dropFirst().firstIndex(where: short.contains), text.index(after: letter) == text.endIndex {
                index += 1
            }
        }
        return (options, others)
    }

    private func takesValue(_ name: Substring) -> Bool {
        long.contains(String(name)) || takesStarts && !name.isEmpty && long.contains { $0.hasPrefix(name) }
    }

    /// Whether these options say that nothing is to be done but to tell what would be.
    /// - Parameter letter: the short form of "--dry-run"
    func isTrial(_ arguments: [ShellWord], letter: Character?) -> Bool {
        let options = split(arguments).options.map(\.text)
        guard !options.contains(where: { $0.hasPrefix("--no-d") || $0 == "--no-n" }) else { return false }
        return options.contains { option in
            if option.hasPrefix("--") { return option == "--dry-run" }
            // What follows a letter with a value is the value.
            return letter.map(option.dropFirst().prefix { !short.contains($0) }.contains) ?? false
        }
    }

    static let gitClean = ValueOptions(short: "e", long: ["exclude"], takesStarts: true)
    static let gitPush = ValueOptions(short: "o", long: ["push-option", "receive-pack", "exec", "repo"], takesStarts: true)
    static let gitConfig = ValueOptions(short: "f", long: ["file", "blob", "type", "default", "comment", "value", "url"], takesStarts: true)
    static let rsync = ValueOptions(short: "efBTM@", long: [
        "rsh", "rsync-path", "exclude", "include", "filter", "exclude-from", "include-from", "files-from", "backup-dir", "suffix", "temp-dir",
        "partial-dir", "compare-dest", "copy-dest", "link-dest", "log-file", "log-file-format", "out-format", "password-file", "chmod", "chown",
        "usermap", "groupmap", "block-size", "max-size", "min-size", "max-delete", "timeout", "contimeout", "port", "address", "sockopts", "bwlimit",
        "protocol", "iconv", "info", "debug", "skip-compress", "compress-level", "compress-choice", "modify-window", "remote-option", "outbuf",
    ])
    static let scp = ValueOptions(short: "cDFiJloPSX")
}

/// Options that name another program, or one that is given to a shell.
struct ProgramOptions {
    var letters = ""
    var long: [String] = []
    /// "-exec" is one name and not five letters.
    var isOneDash = false

    static let all: [String: ProgramOptions] = {
        let tar = ProgramOptions(letters: "I", long: ["use-compress-program", "to-command", "info-script", "new-volume-script", "rsh-command", "checkpoint-action"])
        let sort = ProgramOptions(long: ["compress-program"])
        return [
            "tar": tar, "gtar": tar, "bsdtar": tar, "sort": sort, "gsort": sort,
            "man": .init(letters: "P", long: ["pager"]), "rg": .init(long: ["pre", "hostname-bin"]),
            "zip": .init(long: ["TT", "unzip-command"], isOneDash: true), "go": .init(long: ["exec", "toolexec", "vettool"], isOneDash: true),
            "deno": .init(long: ["eval"]),
        ]
    }()
}

/// Programs of which it is known what they print or read.
enum KnownPrograms {
    /// Whether a program called like this prints settings for a shell, to be run by it. Any other word could end up in them.
    static func isSetup(_ name: String, _ words: [String]) -> Bool {
        guard let first = words.first else { return name == "ssh-agent" }
        let rest = words.dropFirst(), hasShell = rest.contains(where: shells.contains)
        guard rest.allSatisfy({ shells.contains($0) || setupOptions.contains($0) }) else { return false }
        return switch name {
        case "ssh-agent": rest.isEmpty && ["-s", "-c"].contains(first)
        case "conda": words.count == 2 && first.hasPrefix("shell.") && shells.contains(String(first.dropFirst(6))) && words[1] == "hook"
        case "brew": first == "shellenv"
        case "fnm", "opam": first == "env"
        case "fzf": rest.isEmpty && ["--zsh", "--bash"].contains(first)
        case "npm": words == ["completion"]
        case "mise": hasShell && ["activate", "completion"].contains(first)
        case "direnv": hasShell && first == "hook"
        case "pyenv", "rbenv", "nodenv", "goenv", "jenv", "swiftenv": first == "init" || first == "virtualenv-init"
        case "zoxide", "starship", "atuin": hasShell && first == "init"
        case "kubectl", "helm", "gh", "docker", "pnpm", "rustup", "supabase": hasShell && ["completion", "completions"].contains(first)
        default: false
        }
    }

    private static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "posix"]
    private static let setupOptions: Set<String> = [
        "-", "hook", "-s", "--shell", "--shell=zsh", "--shell=bash", "--path", "--no-rehash", "--use-on-cd", "--shims", "--quiet", "--print-full-init", "--no-cmd",
    ]

    /// Those that take statements for a database.
    static let databases: Set<String> = [
        "psql", "pgcli", "mysql", "mariadb", "sqlite3", "sqlite", "duckdb", "sqlcmd", "clickhouse", "clickhouse-client", "cockroach", "bq", "snowsql", "usql",
        "turso", "supabase", "wrangler",
    ]
    static let editors: Set<String> = ["vi", "vim", "nvim", "ex", "view", "mvim"]
    /// Those with code of their own in an option.
    static let codeOptions: Set<String> = ["lldb", "gdb", "blender", "Blender"]
}

/// Lines that give a skill, a command or a subagent of Claude Code more rights, or start something with it.
enum Rights {
    private static let keys = ["allowed-tools", "hooks", "permissionMode", "mcpServers"].map { Array($0.utf8) }

    /// They stand at the start of a line. A command may have it in quotes, with "\n" for a new line.
    static func areGiven(in text: some Collection<UInt8>) -> Bool {
        let bytes = Array(text)
        return bytes.indices.contains { start in
            guard keys.contains(where: { bytes[start...].starts(with: $0) }), isStart(start, in: bytes) else { return false }
            let end = bytes[start...].firstIndex { !$0.isNamePart && $0 != "-" } ?? bytes.count
            return bytes[end...].first { !" \t\r\n'\"".utf8.contains($0) }.map { $0 == ":" } ?? false
        } || hasHiddenKey(bytes)
    }

    /// At the start of a line, or where YAML allows a key as well: "{a: b, key: c}", "? key", "!!str key", "&name key".
    private static func isStart(_ place: Int, in bytes: [UInt8]) -> Bool {
        var before = bytes[..<place]
        if let quote = before.last, "'\"".utf8.contains(quote) { return true }
        while let last = before.last, " \t'\"".utf8.contains(last) { before.removeLast() }
        guard let last = before.last, !"\n\r{,?".utf8.contains(last) else { return true }
        if last == "n", before.dropLast().last == "\\" { return true }
        let word = before.reversed().prefix { !$0.isBlank && !"\n\r'\"".utf8.contains($0) }.last
        return before.count < place && (word == "!" || word == "&")
    }

    /// "allowed\x2dtools" in quotes is the same key, and nobody writes it like this by accident.
    private static func hasHiddenKey(_ bytes: [UInt8]) -> Bool {
        bytes.split { $0 == "\n" || $0 == "\r" }.contains { line in
            let line = line.drop { " \t{?".utf8.contains($0) }
            guard line.first == "\"", let end = line.dropFirst().firstIndex(of: UInt8(ascii: "\"")) else { return false }
            return line[..<end].contains(UInt8(ascii: "\\")) && line[(end + 1)...].first { !$0.isBlank } == UInt8(ascii: ":")
        }
    }
}

/// A program that starts the one named after its own options.
struct Helper {
    /// Options that are followed by a value.
    let short: String
    let long: Set<String>
    /// Words between the options and the program.
    var others = 0
    /// Puts its words together and gives them to a shell.
    var takesText = false
    /// Which "a=b" before the program sets a variable. Everywhere else that is the name of a program.
    var takes = Variables.none

    enum Variables { case none, valid, any }

    static let all: [String: Helper] = {
        var all: [String: Helper] = [
            "env": .init(short: "uCPS", long: ["unset", "chdir", "split-string"], takes: .any),
            "exec": .init(short: "a", long: []),
            "time": .init(short: "fo", long: ["format", "output"], takes: .valid),
            "nice": .init(short: "n", long: ["adjustment"]),
            "ionice": .init(short: "cnp", long: ["class", "classdata"]),
            "stdbuf": .init(short: "ioe", long: ["input", "output", "error"]),
            "timeout": .init(short: "sk", long: ["signal", "kill-after"], others: 1),
            "caffeinate": .init(short: "tw", long: []),
            "arch": .init(short: "", long: ["arch", "d", "e"]),
            "repeat": .init(short: "", long: [], others: 1, takes: .valid),
            "nocorrect": .init(short: "", long: [], takes: .valid),
            "xcrun": .init(short: "", long: ["sdk", "toolchain"]),
            "sandbox-exec": .init(short: "fnpD", long: []),
            "script": .init(short: "tTF", long: [], others: 1),
            "sudo": .init(short: "ugpCcrtTUDRh", long: [
                "user", "group", "host", "prompt", "chdir", "chroot", "close-from", "role", "type", "command-timeout", "other-user", "login-class",
            ], takes: .any),
            "doas": .init(short: "Cau", long: []),
            "su": .init(short: "", long: [], takesText: true),
            "xargs": .init(
                short: "IJELnPRSsda", long: ["arg-file", "delimiter", "max-lines", "max-args", "max-procs", "max-chars", "process-slot-var"]
            ),
            "watch": .init(short: "n", long: ["interval"], takesText: true),
            "parallel": .init(short: "jIknNLsaSC", long: ["jobs", "arg-file", "delay", "timeout", "colsep"], takesText: true),
            "eval": .init(short: "", long: [], takesText: true),
            "cross-env": .init(short: "", long: [], takes: .any),
            "screen": .init(short: "ScTtshpe", long: []),
        ]
        for name in ["command", "builtin", "nohup", "setsid", "noglob", "unbuffer", "busybox", "-"] {
            all[name] = .init(short: "", long: [])
        }
        // As Homebrew calls them.
        for name in ["time", "nice", "stdbuf", "timeout", "env", "xargs"] { all["g" + name] = all[name] }
        return all
    }()

    /// - Returns: the program with what it is given, where values of options and other words before it are, and the variables
    ///   set there.
    func skip(in arguments: [ShellWord]) -> (rest: [ShellWord], values: [Int], assignments: [(name: String, value: ShellWord?)]) {
        var index = 0, values: [Int] = []
        var assignments: [(name: String, value: ShellWord?)] = []
        while index < arguments.count {
            let word = arguments[index], text = word.text
            index += 1
            if text == "--" { break }
            if text.hasPrefix("-"), text != "-" {
                let letters = text.dropFirst(text.hasPrefix("--") ? 2 : 1)
                var hasValue = long.contains(String(letters))
                // A value can be right behind its letter.
                if !hasValue, !text.hasPrefix("--"), let value = letters.firstIndex(where: short.contains) {
                    hasValue = letters.index(after: value) == letters.endIndex
                }
                if hasValue {
                    values.append(index)
                    index += 1
                }
            } else if others == 0, let (name, value, isAddition) = variable(in: word) {
                assignments.append((name, isAddition ? nil : value))
            } else if takes == .any, let end = word.bytes.firstIndex(of: UInt8(ascii: "=")), end > 0,
                !word.bytes[..<end].contains(where: ShellWord.Unknown.contains) {
                // Also with a name that no shell would take.
            } else if text != "-" {
                index -= 1
                break
            }
        }
        values += index..<index + others
        index += others
        while others > 0, index < arguments.count, let (name, value, isAddition) = variable(in: arguments[index]) {
            assignments.append((name, isAddition ? nil : value))
            index += 1
        }
        return (Array(arguments.dropFirst(index)), values.filter { $0 < arguments.count }, assignments)
    }

    private func variable(in word: ShellWord) -> (name: String, value: ShellWord, isAddition: Bool)? {
        switch takes {
        case .none: nil
        case .valid: word.assignment
        case .any: word.textAssignment
        }
    }
}

/// A tool of a project that starts a program after words of its own: "uv run", "npm exec".
struct Runner {
    /// Without any the program follows at once.
    var verbs: [[String]] = []
    let options: Helper
    /// Options with a command for a shell.
    var texts: [String] = []
    /// Something else can come before the program, up to "--".
    var hasNames = false
    /// An option with a program that takes the place of the one in a container, and is given what follows.
    var replacement: String?

    static let all: [String: Runner] = {
        let node = Helper(short: "pcwCF", long: ["package", "call", "workspace", "prefix", "dir", "filter", "cwd"])
        let python = Helper(short: "pCPifn", long: [
            "with", "with-editable", "with-requirements", "extra", "group", "only-group", "no-group", "no-extra", "python", "env-file", "directory",
            "project", "package", "index", "default-index", "index-url", "extra-index-url", "find-links", "cache-dir", "config-file", "from", "name", "prefix",
        ])
        let call = ["c", "call"]
        var all: [String: Runner] = [
            "uv": .init(verbs: [["run"], ["tool", "run"]], options: python),
            "uvx": .init(options: python),
            "npm": .init(verbs: [["exec"], ["x"]], options: node, texts: call),
            "npx": .init(options: node, texts: call),
            "bunx": .init(options: node),
            "bun": .init(verbs: [["x"]], options: node),
            "mise": .init(verbs: [["exec"], ["x"]], options: .init(short: "cCEj", long: ["command", "cd", "env", "jobs"]), texts: ["c", "command"], hasNames: true),
            "direnv": .init(verbs: [["exec"]], options: .init(short: "", long: [], others: 1)),
            "op": .init(verbs: [["run"]], options: .init(short: "", long: ["env-file", "account", "environment"])),
            "dotenv": .init(options: .init(short: "efvc", long: ["file"]), hasNames: true),
            "bundle": .init(verbs: [["exec"]], options: .init(short: "", long: ["gemfile"])),
            "nix-shell": .init(options: .init(short: "pIA", long: ["run", "command", "packages"]), texts: ["run", "command"]),
            "tmux": .init(
                verbs: ["new-session", "new", "new-window", "neww", "split-window", "splitw", "respawn-pane", "send-keys", "send"].map { [$0] },
                options: .init(short: "LSfcnstxyFeN", long: [], takesText: true)
            ),
        ]
        let container = Helper(short: "acehlmpuvw", long: [
            "add-host", "annotation", "attach", "blkio-weight", "cap-add", "cap-drop", "cgroup-parent", "cgroupns", "cidfile", "cpu-period", "cpu-quota",
            "cpu-shares", "cpus", "cpuset-cpus", "cpuset-mems", "detach-keys", "device", "dns", "dns-option", "dns-search", "domainname", "entrypoint", "env",
            "env-file", "expose", "gpus", "group-add", "health-cmd", "health-interval", "health-retries", "health-timeout", "hostname", "index", "ip", "ip6",
            "ipc", "isolation", "label", "label-file", "link", "log-driver", "log-opt", "mac-address", "memory", "memory-reservation", "memory-swap", "mount",
            "name", "network", "network-alias", "oom-score-adj", "pid", "pids-limit", "platform", "publish", "pull", "restart", "runtime", "security-opt",
            "shm-size", "stop-signal", "stop-timeout", "storage-opt", "sysctl", "tmpfs", "ulimit", "user", "userns", "uts", "volume", "volume-driver",
            "volumes-from", "workdir",
        ], others: 1)
        for name in ["docker", "podman", "nerdctl"] {
            let verbs = [["exec"], ["run"], ["container", "exec"], ["container", "run"], ["compose", "exec"], ["compose", "run"]]
            all[name] = .init(verbs: verbs, options: container, replacement: "entrypoint")
        }
        for name in ["docker-compose", "podman-compose"] { all[name] = .init(verbs: [["exec"], ["run"]], options: container, replacement: "entrypoint") }
        for name in ["kubectl", "oc"] {
            all[name] = .init(verbs: [["exec"]], options: .init(short: "cnfs", long: ["container", "namespace", "filename", "context"], others: 1), hasNames: true)
        }
        for name in ["pnpm", "yarn"] { all[name] = .init(verbs: [["exec"], ["dlx"]], options: node, texts: call) }
        for name in ["poetry", "pipenv", "pdm", "hatch", "rye", "conda", "mamba", "micromamba"] { all[name] = .init(verbs: [["run"]], options: python) }
        return all
    }()
}

/// A program that runs code in another language.
struct Language {
    /// Options with code.
    let code: String
    /// Options with another value.
    let values: String
    var hasModules = false
    /// "deno eval …".
    var hasEval = false
    var changesFiles = false

    init?(_ name: String) {
        // "python3.12" is python as well.
        switch String(name.reversed().drop { $0.isNumber || $0 == "." || $0 == "-" }.reversed()) {
        case "python", "pythonw", "pypy": (code, values, hasModules) = ("c", "WX", true)
        case "perl": (code, values, changesFiles) = ("eE", "IMmF", true)
        case "ruby": (code, values, changesFiles) = ("e", "rICEF", true)
        case "node", "bun", "tsx", "ts-node": (code, values) = ("ep", "r")
        case "deno": (code, values, hasEval) = ("", "", true)
        case "php": (code, values) = ("rBE", "dfcz")
        case "osascript": (code, values) = ("e", "ls")
        case "lua", "luajit", "rscript": (code, values) = ("e", "l")
        default: return nil
        }
    }
}
