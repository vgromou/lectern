import Foundation

/// Languages offered in a code block's language menu (ids are highlight.js names).
public enum CodeLanguage {
    public static let presets: [(id: String, name: String)] = [
        ("python", "Python"), ("javascript", "JavaScript"), ("typescript", "TypeScript"), ("swift", "Swift"),
        ("kotlin", "Kotlin"), ("java", "Java"), ("go", "Go"), ("rust", "Rust"), ("c", "C"), ("cpp", "C++"),
        ("csharp", "C#"), ("ruby", "Ruby"), ("php", "PHP"), ("bash", "Bash"), ("sql", "SQL"), ("json", "JSON"),
        ("yaml", "YAML"), ("xml", "HTML, XML"), ("css", "CSS"), ("markdown", "Markdown"), ("dockerfile", "Dockerfile"),
        ("diff", "Diff"), ("text", "Plain Text"), ("mermaid", "Mermaid"), ("plantuml", "PlantUML"), ("latex", "LaTeX (math)"),
    ]

    static let aliases: [String: String] = [
        "js": "javascript", "jsx": "javascript", "mjs": "javascript", "ts": "typescript", "tsx": "typescript",
        "py": "python", "sh": "bash", "shell": "bash", "zsh": "bash", "console": "bash", "yml": "yaml",
        "html": "xml", "svg": "xml", "plist": "xml", "c++": "cpp", "cs": "csharp", "c#": "csharp", "rb": "ruby",
        "kt": "kotlin", "golang": "go", "rs": "rust", "md": "markdown", "docker": "dockerfile", "patch": "diff",
        "plaintext": "text", "txt": "text", "puml": "plantuml", "tex": "latex", "math": "latex", "katex": "latex",
        "objc": "objectivec", "jsonc": "json",
    ]

    /// Normalises a fence info string to a highlight.js id.
    public static func normalize(_ declared: String) -> String {
        let l = declared.lowercased().split(separator: " ").first.map(String.init) ?? ""
        return aliases[l] ?? l
    }

    public static func displayName(_ id: String) -> String {
        presets.first { $0.id == id }?.name ?? id.capitalized
    }

    static let mermaidStarts = ["graph", "flowchart", "sequenceDiagram", "classDiagram", "stateDiagram", "stateDiagram-v2", "erDiagram", "gantt", "pie", "journey", "gitGraph", "mindmap", "timeline", "quadrantChart", "sankey-beta", "xychart-beta", "block-beta", "requirementDiagram", "kanban", "architecture-beta", "C4Context"]

    public static func isMermaid(_ code: String) -> Bool {
        let first = code.drop(while: { $0.isWhitespace }).prefix(while: { !$0.isWhitespace })
        return mermaidStarts.contains(String(first))
    }

    public static func isPlantUML(_ code: String) -> Bool {
        let t = code.drop(while: { $0.isWhitespace })
        return ["@startuml", "@startmindmap", "@startwbs", "@startgantt", "@startsalt", "@startjson", "@startyaml"].contains { t.hasPrefix($0) }
    }

    private struct Rule { let pattern: String; let weight: Int }

    private static let rules: [String: [Rule]] = [
        "python": [.init(pattern: #"^\s*def \w+\(.*\):\s*$"#, weight: 4), .init(pattern: #"^\s*(from \w[\w.]* )?import \w"#, weight: 2), .init(pattern: #"^\s*(elif|except|finally)\b.*:\s*$"#, weight: 3), .init(pattern: #"\bself\.\w"#, weight: 2), .init(pattern: #"^\s*class \w+(\(.*\))?:\s*$"#, weight: 4), .init(pattern: #"\bprint\("#, weight: 1), .init(pattern: #"\b(None|True|False)\b"#, weight: 1)],
        "javascript": [.init(pattern: #"\b(const|let|var) \w+ = "#, weight: 2), .init(pattern: #"=>"#, weight: 1), .init(pattern: #"\bfunction\s*\w*\("#, weight: 2), .init(pattern: #"\bconsole\.log\("#, weight: 3), .init(pattern: #"\brequire\(['"]"#, weight: 3), .init(pattern: #"\b(module\.exports|export default)\b"#, weight: 3), .init(pattern: #"\bawait fetch\("#, weight: 2), .init(pattern: #"===|!=="#, weight: 2)],
        "typescript": [.init(pattern: #"\b(interface|type) \w+ ?(=|\{)"#, weight: 4), .init(pattern: #":\s*(string|number|boolean|void|any|unknown)\b"#, weight: 3), .init(pattern: #"\bimport .* from ['"]"#, weight: 1), .init(pattern: #"<\w+>\("#, weight: 1)],
        "swift": [.init(pattern: #"\bfunc \w+\(.*\)\s*(->|\{|throws|async)"#, weight: 4), .init(pattern: #"\b(guard let|if let|struct \w+: \w|@State|@main|import SwiftUI|import Foundation)\b"#, weight: 4), .init(pattern: #"\blet \w+(: \w+)? = "#, weight: 1), .init(pattern: #"\bvar \w+: \w+"#, weight: 2)],
        "kotlin": [.init(pattern: #"\bfun \w+\("#, weight: 4), .init(pattern: #"\bval \w+(: \w+)? = "#, weight: 3), .init(pattern: #"\bdata class\b"#, weight: 4), .init(pattern: #"\bprintln\("#, weight: 1)],
        "java": [.init(pattern: #"\bpublic (static )?(class|void|final)\b"#, weight: 4), .init(pattern: #"\bSystem\.out\.print"#, weight: 4), .init(pattern: #"\bimport java\."#, weight: 4), .init(pattern: #"@Override"#, weight: 3)],
        "go": [.init(pattern: #"^package \w+"#, weight: 4), .init(pattern: #"\bfunc (\(\w+ \*?\w+\) )?\w+\("#, weight: 3), .init(pattern: #":= "#, weight: 2), .init(pattern: #"\bfmt\.\w+\("#, weight: 4), .init(pattern: #"\berr != nil\b"#, weight: 4)],
        "rust": [.init(pattern: #"\bfn \w+(<.*>)?\("#, weight: 4), .init(pattern: #"\blet mut\b"#, weight: 4), .init(pattern: #"\b(impl|pub fn|use std::|println!|Vec<|Option<|Result<)"#, weight: 3), .init(pattern: #"&str\b"#, weight: 2)],
        "c": [.init(pattern: #"#include <\w+\.h>"#, weight: 4), .init(pattern: #"\bprintf\("#, weight: 2), .init(pattern: #"\bint main\("#, weight: 3), .init(pattern: #"\bmalloc\("#, weight: 3)],
        "cpp": [.init(pattern: #"#include <(iostream|vector|string|memory)>"#, weight: 5), .init(pattern: #"\bstd::"#, weight: 4), .init(pattern: #"\bcout\s*<<"#, weight: 4), .init(pattern: #"\btemplate\s*<"#, weight: 3)],
        "csharp": [.init(pattern: #"\busing System"#, weight: 5), .init(pattern: #"\bnamespace \w+"#, weight: 2), .init(pattern: #"\bConsole\.Write"#, weight: 4), .init(pattern: #"\bpublic (async )?Task\b"#, weight: 3), .init(pattern: #"\{ get; set; \}"#, weight: 4)],
        "ruby": [.init(pattern: #"^\s*def \w+[?!]?(\(.*\))?\s*$"#, weight: 3), .init(pattern: #"^\s*end\s*$"#, weight: 2), .init(pattern: #"\bputs\b"#, weight: 3), .init(pattern: #"\brequire ['"]"#, weight: 2), .init(pattern: #"\.each do \|"#, weight: 4)],
        "php": [.init(pattern: #"<\?php"#, weight: 8), .init(pattern: #"\$\w+\s*="#, weight: 2), .init(pattern: #"\becho\b"#, weight: 1), .init(pattern: #"->\w+\("#, weight: 1)],
        "bash": [.init(pattern: #"^#!/(usr/)?bin/(env )?(ba|z)?sh"#, weight: 8), .init(pattern: #"^\s*\$ \w"#, weight: 3), .init(pattern: #"^\s*(git|brew|npm|cd|ls|echo|export|sudo|curl|mkdir|cat|grep|xcodebuild|swift|docker|kubectl|pip|yarn|make) "#, weight: 3), .init(pattern: #"\$\{?\w+\}?"#, weight: 1), .init(pattern: #"\s--?\w[\w-]*"#, weight: 1), .init(pattern: #"\b(fi|then|esac|done)\b"#, weight: 2)],
        "sql": [.init(pattern: #"(?i)\bselect\b.+\bfrom\b"#, weight: 5), .init(pattern: #"(?i)\b(insert into|update \w+ set|delete from|create table|alter table|inner join|left join|group by|order by)\b"#, weight: 4), .init(pattern: #"(?i)\bwhere\b"#, weight: 1)],
        "json": [.init(pattern: #"^\s*[\{\[]\s*$"#, weight: 1), .init(pattern: #"^\s*"[^"]+"\s*:\s*"#, weight: 3)],
        "yaml": [.init(pattern: #"^\s*[\w.-]+:\s+\S"#, weight: 1), .init(pattern: #"^\s*[\w.-]+:\s*$"#, weight: 2), .init(pattern: #"^\s*- \w[\w.-]*:\s"#, weight: 3), .init(pattern: #"^---\s*$"#, weight: 1)],
        "xml": [.init(pattern: #"^\s*<\?xml"#, weight: 8), .init(pattern: #"</\w+>"#, weight: 3), .init(pattern: #"<\w+( \w+="[^"]*")*\s*/?>"#, weight: 2), .init(pattern: #"<!DOCTYPE html>"#, weight: 8)],
        "css": [.init(pattern: #"^\s*[.#]?[\w-]+(\s*[,>+~]\s*[.#]?[\w-]+)*\s*\{\s*$"#, weight: 3), .init(pattern: #"^\s*[\w-]+\s*:\s*[^;]+;\s*$"#, weight: 2), .init(pattern: #"@media\b"#, weight: 4)],
        "dockerfile": [.init(pattern: #"^FROM \S+"#, weight: 6), .init(pattern: #"^(RUN|COPY|WORKDIR|ENTRYPOINT|CMD|EXPOSE|ENV|ARG) "#, weight: 3)],
        "diff": [.init(pattern: #"^@@ .* @@"#, weight: 6), .init(pattern: #"^(\+\+\+|---) [ab]/"#, weight: 6), .init(pattern: #"^[+-][^+-]"#, weight: 1)],
        "markdown": [.init(pattern: #"^#{1,6} \w"#, weight: 3), .init(pattern: #"\[[^\]]+\]\([^)]+\)"#, weight: 2), .init(pattern: #"^\s*[-*] \w"#, weight: 1)],
    ]

    /// Best-guess language for a code block without a declared language; nil when nothing scores.
    public static func detect(_ code: String) -> String? {
        if isMermaid(code) { return "mermaid" }
        if isPlantUML(code) { return "plantuml" }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if let f = trimmed.first, f == "{" || f == "[", JSONParser.parse(trimmed, choice: .json).isParsed { return "json" }
        let lines = code.split(separator: "\n", omittingEmptySubsequences: true).prefix(200).map(String.init)
        var best: (String, Int)? = nil
        for (lang, rs) in rules {
            var score = 0
            for r in rs {
                guard let re = try? NSRegularExpression(pattern: r.pattern, options: [.anchorsMatchLines]) else { continue }
                for l in lines where re.firstMatch(in: l, range: NSRange(location: 0, length: (l as NSString).length)) != nil {
                    score += r.weight
                }
            }
            if score > (best?.1 ?? 0) || (score == best?.1 && lang < best!.0) { best = (lang, score) }
        }
        guard let b = best, b.1 >= 3 else { return nil }
        // TypeScript shares JavaScript's syntax; prefer it only when it has its own markers.
        return b.0
    }
}
