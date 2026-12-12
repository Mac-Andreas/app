import AppKit
import Foundation
import SwiftUI
import Translation

struct Options {
    enum Mode { case translate, status, list, download, help }
    var mode = Mode.translate
    var from = "en"
    var to: String?
    var input: String?
    var output: String?
    var batch = 100
    var strategy: String?
    var mark = false
}

func fail(_ message: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("translate: \(message)\n".utf8))
    exit(code)
}

func note(_ message: String) {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
}

func parseOptions(_ args: [String]) -> Options {
    var o = Options()
    var i = 0
    func value(_ flag: String) -> String {
        i += 1
        guard i < args.count else { fail("\(flag) needs a value (see --help)") }
        return args[i]
    }
    while i < args.count {
        let a = args[i]
        switch a {
        case "--from": o.from = value(a)
        case "--to": o.to = value(a)
        case "--in": o.input = value(a)
        case "--out": o.output = value(a)
        case "--batch":
            guard let n = Int(value(a)), n > 0 else { fail("--batch needs a positive number") }
            o.batch = n
        case "--strategy":
            let s = value(a)
            guard s == "fast" || s == "quality" else { fail("--strategy is fast or quality") }
            o.strategy = s
        case "--mark": o.mark = true
        case "--status": o.mode = .status
        case "--list": o.mode = .list
        case "--download": o.mode = .download
        case "-h", "--help": o.mode = .help
        default: fail("unknown argument \(a) (see --help)")
        }
        i += 1
    }
    if o.mode == .translate || o.mode == .status || o.mode == .download, o.to == nil {
        fail("--to <language code> is required (see --help)")
    }
    return o
}

let usage = """
    usage: translate --from en --to <code> [--in file.jsonl] [--out file.jsonl] [--batch N] [--strategy fast|quality] [--mark]
           translate --status --to <code> [--from en]     exit 0 installed, 2 needs download, 3 unsupported
           translate --list [--from en]
           translate --download --to <code>               show the system's download prompt for the pair

    Input and output are JSON lines {"id": n, "text": "..."}; placeholders ⟦…⟧, [N] and {N} are kept intact.
    Codes are BCP 47 as MacAndreas uses them: de, fr, pt (Brazil), pt-PT, zh-Hans, zh-Hant, nb, es, ja, ...
    """

let englishNames = Locale(identifier: "en")

func language(_ code: String) -> Locale.Language {
    let aliases = ["no": "nb", "zh-CN": "zh-Hans", "zh-TW": "zh-Hant", "pt-BR": "pt", "iw": "he", "in": "id"]
    return Locale.Language(identifier: aliases[code] ?? code)
}

var regionalVariants: [String: Int] = [:], supportedMaximal: Set<String> = []

func displayName(_ l: Locale.Language) -> String {
    let m = Locale.Language(identifier: l.maximalIdentifier)
    let code = m.languageCode?.identifier ?? l.minimalIdentifier
    var id = code
    if code == "zh", let s = m.script?.identifier { id += "-" + s }
    if (regionalVariants[code] ?? 0) > 1, supportedMaximal.contains(l.maximalIdentifier), let r = m.region?.identifier { id += "-" + r }
    return englishNames.localizedString(forIdentifier: id) ?? l.minimalIdentifier
}

@available(macOS 15.0, *)
func loadVariants(_ languages: [Locale.Language]) {
    for l in languages {
        regionalVariants[l.languageCode?.identifier ?? "", default: 0] += 1
        supportedMaximal.insert(l.maximalIdentifier)
    }
}

let placeholderPattern = #/⟦[^⟦⟧\n]{1,32}⟧|\[[0-9]{1,4}\]|\{[0-9]{1,4}\}/#
let loosePlaceholderPattern = #/(?:[⟦\[［【〔〖{｛(（]|\u{FFFD}{1,3})\s*([0-9]{1,4})\s*(?:[⟧\]］】〕〗}｝)）]|\u{FFFD}{1,3})/#

func placeholders(_ s: String) -> [String] {
    s.matches(of: placeholderPattern).map { String($0.output) }.sorted()
}

func hasWords(_ s: String) -> Bool {
    s.replacing(placeholderPattern, with: "").unicodeScalars.contains { CharacterSet.letters.contains($0) }
}

func repaired(_ output: String, expected: [String]) -> String? {
    var byNumber: [String: String] = [:]
    for p in expected {
        let digits = p.filter(\.isASCII).filter(\.isNumber)
        guard !digits.isEmpty else { continue }
        if let other = byNumber[digits], other != p { return nil }
        byNumber[digits] = p
    }
    guard !byNumber.isEmpty else { return nil }
    let fixed = output.replacing(loosePlaceholderPattern) { m in byNumber[String(m.output.1)] ?? String(m.output.0) }
    return placeholders(fixed) == expected ? fixed : nil
}

func pieces(_ s: String) -> [(String, Bool)] {
    var out: [(String, Bool)] = []
    var rest = s[...]
    while let m = rest.firstMatch(of: placeholderPattern) {
        if m.range.lowerBound > rest.startIndex { out.append((String(rest[..<m.range.lowerBound]), false)) }
        out.append((String(m.output), true))
        rest = rest[m.range.upperBound...]
    }
    if !rest.isEmpty { out.append((String(rest), false)) }
    return out
}

func trimmedParts(_ s: String) -> (String, String, String) {
    let scalars = Array(s.unicodeScalars)
    var a = 0, b = scalars.count
    while a < b, CharacterSet.whitespacesAndNewlines.contains(scalars[a]) { a += 1 }
    while b > a, CharacterSet.whitespacesAndNewlines.contains(scalars[b - 1]) { b -= 1 }
    func str(_ r: Range<Int>) -> String { var u = String.UnicodeScalarView(); u.append(contentsOf: scalars[r]); return String(u) }
    return (str(0..<a), str(a..<b), str(b..<scalars.count))
}

enum PairStatus: String { case installed, needsDownload = "needs-download", unsupported }

@available(macOS 15.0, *)
func availability(_ strategy: String?) -> LanguageAvailability {
    return LanguageAvailability()
}

@available(macOS 15.0, *)
func pairStatus(_ from: Locale.Language, _ to: Locale.Language, _ strategy: String?) async -> PairStatus {
    switch await availability(strategy).status(from: from, to: to) {
    case .installed: return .installed
    case .supported: return .needsDownload
    default: return .unsupported
    }
}

let settingsPath = "System Settings › General › Language & Region › Translation Languages"

@available(macOS 15.0, *)
func statusMessage(_ s: PairStatus, _ from: Locale.Language, _ to: Locale.Language, code: String) -> String {
    let source = from.languageCode.flatMap { englishNames.localizedString(forLanguageCode: $0.identifier) } ?? displayName(from)
    let pair = "\(source) → \(displayName(to)) (\(code))"
    switch s {
    case .installed: return "\(pair) is installed"
    case .needsDownload:
        return "\(pair) is supported but not downloaded on this Mac. Add \(displayName(to)) in \(settingsPath), or run: translate --download --to \(code)"
    case .unsupported: return "\(pair) is not supported by Apple's Translation on this Mac"
    }
}

@available(macOS 15.0, *)
func runStatus(_ o: Options) async -> Int32 {
    let from = language(o.from), to = language(o.to!)
    loadVariants(await availability(o.strategy).supportedLanguages)
    let s = await pairStatus(from, to, o.strategy)
    print("\(o.to!) \(s.rawValue) \(displayName(to))")
    note(statusMessage(s, from, to, code: o.to!))
    return s == .installed ? 0 : s == .needsDownload ? 2 : 3
}

@available(macOS 15.0, *)
func runList(_ o: Options) async -> Int32 {
    let from = language(o.from)
    let avail = availability(o.strategy)
    var rows: [(String, String, String)] = []
    let languages = await avail.supportedLanguages
    loadVariants(languages)
    for l in languages {
        let s = await pairStatus(from, l, o.strategy)
        if s == .unsupported { continue }
        rows.append((l.minimalIdentifier, s.rawValue, displayName(l)))
    }
    let width = rows.map(\.0.count).max() ?? 0
    for r in rows.sorted(by: { $0.0 < $1.0 }) {
        print(r.0.padding(toLength: width, withPad: " ", startingAt: 0) + "  "
              + r.1.padding(toLength: 14, withPad: " ", startingAt: 0) + "  " + r.2)
    }
    return 0
}

struct Item { let id: Any; let text: String }

enum Outcome { case unchanged, translated, intact, repaired, split, englishPlaceholders, failed }

struct NotInstalled: Error {}

@available(macOS 26.0, *)
final class Translator {
    let session: TranslationSession
    let mark: Bool

    init(from: Locale.Language, to: Locale.Language, strategy: String?, mark: Bool) {
        session = TranslationSession(installedSource: from, target: to)
        self.mark = mark
    }

    func request(_ text: String, _ id: Int) -> TranslationSession.Request {
        TranslationSession.Request(sourceText: text, clientIdentifier: String(id))
    }

    func text(of r: TranslationSession.Response) -> String {
        r.targetText
    }

    func translate(_ texts: [String]) async throws -> [String?] {
        var out = [String?](repeating: nil, count: texts.count)
        if texts.isEmpty { return out }
        do {
            let responses = try await session.translations(from: texts.indices.map { request(texts[$0], $0) })
            for r in responses {
                if let id = r.clientIdentifier, let i = Int(id), out.indices.contains(i) { out[i] = text(of: r) }
            }
            return out
        } catch TranslationError.notInstalled {
            throw NotInstalled()
        } catch {
            for i in texts.indices {
                do {
                    out[i] = try await session.translations(from: [request(texts[i], i)]).first.map(text(of:))
                } catch TranslationError.notInstalled {
                    throw NotInstalled()
                } catch {
                    note("translate: could not translate \(texts[i].debugDescription): \(error.localizedDescription)")
                }
            }
            return out
        }
    }
}

func readInput(_ path: String?) -> [Item] {
    let data: Data
    if let path {
        guard let d = FileManager.default.contents(atPath: path) else { fail("cannot read \(path)") }
        data = d
    } else {
        data = FileHandle.standardInput.readDataToEndOfFile()
    }
    guard let text = String(data: data, encoding: .utf8) else { fail("input is not UTF-8") }
    var items: [Item] = []
    for (n, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
        if line.allSatisfy(\.isWhitespace) { continue }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let id = obj["id"], let t = obj["text"] as? String
        else { fail("line \(n + 1): expected {\"id\": n, \"text\": \"...\"}") }
        items.append(Item(id: id, text: t))
    }
    return items
}

func writeOutput(_ items: [Item], _ texts: [String], _ path: String?) {
    var out = Data()
    for (item, t) in zip(items, texts) {
        guard let line = try? JSONSerialization.data(withJSONObject: ["id": item.id, "text": t],
                                                     options: [.sortedKeys, .withoutEscapingSlashes])
        else { fail("cannot encode id \(item.id)") }
        out.append(line)
        out.append(0x0A)
    }
    if let path, path.hasPrefix("/dev/") {
        guard let h = FileHandle(forWritingAtPath: path) else { fail("cannot write \(path)") }
        h.write(out)
    } else if let path {
        let part = path + ".part"
        guard FileManager.default.createFile(atPath: part, contents: out) else { fail("cannot write \(part)") }
        _ = try? FileManager.default.removeItem(atPath: path)
        do { try FileManager.default.moveItem(atPath: part, toPath: path) } catch { fail("cannot write \(path): \(error.localizedDescription)") }
    } else {
        FileHandle.standardOutput.write(out)
    }
}

@available(macOS 26.0, *)
func runTranslate(_ o: Options) async -> Int32 {
    let started = Date()
    let from = language(o.from), to = language(o.to!)
    loadVariants(await availability(o.strategy).supportedLanguages)
    let status = await pairStatus(from, to, o.strategy)
    if status != .installed { fail(statusMessage(status, from, to, code: o.to!), status == .needsDownload ? 2 : 3) }

    let items = readInput(o.input)
    var uniques: [String] = [], weight: [Int] = [], index: [String: Int] = [:]
    for item in items {
        if let u = index[item.text] { weight[u] += 1 } else { index[item.text] = uniques.count; uniques.append(item.text); weight.append(1) }
    }
    var result = uniques
    var outcome = [Outcome](repeating: .unchanged, count: uniques.count)
    let todo = uniques.indices.filter { hasWords(uniques[$0]) }

    let total = items.count
    var done = total - todo.reduce(0) { $0 + weight[$1] }
    note("translated \(done) of \(total)")

    let translator = Translator(from: from, to: to, strategy: o.strategy, mark: o.mark)
    do {
        var start = 0
        while start < todo.count {
            let batch = Array(todo[start..<min(start + o.batch, todo.count)])
            start += batch.count
            let got = try await translator.translate(batch.map { uniques[$0] })

            var retry: [Int] = []
            for (k, u) in batch.enumerated() {
                guard let t = got[k] else { outcome[u] = .failed; continue }
                let expected = placeholders(uniques[u])
                if placeholders(t) == expected {
                    result[u] = t; outcome[u] = expected.isEmpty ? .translated : .intact
                } else if let fixed = repaired(t, expected: expected) {
                    result[u] = fixed; outcome[u] = .repaired
                } else {
                    retry.append(u)
                }
            }
            if !retry.isEmpty {
                var fragments: [String] = []
                let cut = retry.map { pieces(uniques[$0]) }
                for p in cut { for (s, isPH) in p where !isPH && hasWords(s) { fragments.append(trimmedParts(s).1) } }
                let translated = try await translator.translate(fragments)
                var f = 0
                for (r, u) in retry.enumerated() {
                    var joined = "", ok = true
                    for (s, isPH) in cut[r] {
                        if isPH || !hasWords(s) { joined += s; continue }
                        let (lead, _, trail) = trimmedParts(s)
                        if let t = translated[f] { joined += lead + t + trail } else { ok = false }
                        f += 1
                    }
                    if ok && placeholders(joined) == placeholders(uniques[u]) {
                        result[u] = joined; outcome[u] = .split
                    } else {
                        outcome[u] = .englishPlaceholders
                    }
                }
            }
            done += batch.reduce(0) { $0 + weight[$1] }
            note("translated \(done) of \(total)")
        }
    } catch {
        fail(statusMessage(.needsDownload, from, to, code: o.to!), 2)
    }

    writeOutput(items, items.map { result[index[$0.text]!] }, o.output)

    var count: [Outcome: Int] = [:]
    for (u, w) in weight.enumerated() { count[outcome[u], default: 0] += w }
    let c = { (k: Outcome) in count[k] ?? 0 }
    let withPlaceholders = c(.intact) + c(.repaired) + c(.split) + c(.englishPlaceholders)
    let seconds = Date().timeIntervalSince(started)
    note("summary: \(total) texts (\(uniques.count) distinct); translated \(c(.translated) + c(.intact) + c(.repaired) + c(.split)); "
         + "unchanged \(c(.unchanged)) (no words); placeholders in \(withPlaceholders): \(c(.intact)) intact, \(c(.repaired)) repaired, "
         + "\(c(.split)) split and retranslated, \(c(.englishPlaceholders)) kept in English; failed \(c(.failed)) (kept in English); "
         + String(format: "%.1f s, %.0f texts/s", seconds, seconds > 0 ? Double(total) / seconds : 0))
    return 0
}

@available(macOS 15.0, *)
struct DownloadView: View {
    let configuration: TranslationSession.Configuration
    let from: Locale.Language, to: Locale.Language, code: String
    var body: some View {
        Text("MacAndreas needs \(displayName(to)) for translation.\nmacOS will ask to download it.")
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(minWidth: 380)
            .translationTask(configuration) { session in
                do {
                    try await session.prepareTranslation()
                } catch {
                    note("translate: download not done: \(error.localizedDescription)")
                    exit(2)
                }
                var s = await pairStatus(from, to, nil)
                for _ in 0..<900 where s == .needsDownload {
                    try? await Task.sleep(for: .seconds(1))
                    s = await pairStatus(from, to, nil)
                }
                note(statusMessage(s, from, to, code: code))
                exit(s == .installed ? 0 : s == .needsDownload ? 2 : 3)
            }
    }
}

final class CloseQuits: NSObject, NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        note("translate: download prompt closed")
        exit(2)
    }
}

@available(macOS 15.0, *)
@MainActor
func runDownload(_ o: Options) -> Never {
    let from = language(o.from), to = language(o.to!), code = o.to!
    let app = NSApplication.shared
    let delegate = CloseQuits()
    Task { @MainActor in
        loadVariants(await availability(o.strategy).supportedLanguages)
        let s = await pairStatus(from, to, o.strategy)
        if s != .needsDownload {
            note(statusMessage(s, from, to, code: code))
            exit(s == .installed ? 0 : 3)
        }
        app.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 110),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Translation Language"
        window.isReleasedWhenClosed = false
        window.delegate = delegate
        window.contentView = NSHostingView(rootView: DownloadView(
            configuration: .init(source: from, target: to), from: from, to: to, code: code))
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
    }
    withExtendedLifetime(delegate) { app.run() }
    exit(2)
}

@main
struct Main {
    static func main() {
        let o = parseOptions(Array(CommandLine.arguments.dropFirst()))
        if o.mode == .help { print(usage); exit(0) }
        guard #available(macOS 26.0, *) else {
            if o.mode == .list { exit(0) }
            if o.mode == .status { print("\(o.to!) unsupported") }
            fail("translating from a command-line tool needs macOS 26 or later", 3)
        }
        if o.mode == .download { MainActor.assumeIsolated { runDownload(o) } }
        Task {
            switch o.mode {
            case .status: exit(await runStatus(o))
            case .list: exit(await runList(o))
            default: exit(await runTranslate(o))
            }
        }
        dispatchMain()
    }
}
