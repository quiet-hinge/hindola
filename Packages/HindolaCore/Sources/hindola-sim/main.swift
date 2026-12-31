import Foundation
import HindolaSim

// hindola-sim [--runs N] [--steps N] [--seed N] [--out DIR] [--replay FILE]
// Plays random scenarios against the engine in a simulated Mac and writes
// report.json (every run) and summary.md (what broke, with shrunk repros).

// Dictionary order must not vary between runs, or a failure found in a sweep
// may not replay: restart with deterministic hashing if it's off.
if ProcessInfo.processInfo.environment["SWIFT_DETERMINISTIC_HASHING"] == nil {
    setenv("SWIFT_DETERMINISTIC_HASHING", "1", 1)
    let path = Bundle.main.executablePath ?? CommandLine.arguments[0]
    var argv = CommandLine.arguments.map { strdup($0) } + [nil]
    execv(path, &argv)
}

var runs = 300, steps = 60, seed: UInt64 = 1
var out = "sim-report"
var replay: String?
var only: UInt64?
var args = CommandLine.arguments.dropFirst().makeIterator()
while let a = args.next() {
    switch a {
    case "--runs": runs = Int(args.next() ?? "") ?? runs
    case "--steps": steps = Int(args.next() ?? "") ?? steps
    case "--seed": seed = UInt64(args.next() ?? "") ?? seed
    case "--out": out = args.next() ?? out
    case "--replay": replay = args.next()
    case "--trace": break
    case "--only": only = UInt64(args.next() ?? "")
    default: print("unknown option \(a)"); exit(2)
    }
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

if replay != nil || only != nil {
    let scenario = try replay.map { try JSONDecoder().decode(Scenario.self, from: Data(contentsOf: URL(fileURLWithPath: $0))) }
        ?? Generator.scenario(seed: only!, steps: steps)
    let r = Runner(scenario)
    if CommandLine.arguments.contains("--trace") { r.trace = { print($0) } }
    r.run(stopEarly: false)
    for v in r.violations { print("step \(v.step) [\(v.kind)] \(v.detail)") }
    print(r.violations.isEmpty ? "clean" : "\(r.violations.count) violations")
    exit(r.violations.isEmpty ? 0 : 1)
}

struct RunResult: Codable {
    var seed: UInt64
    var violations: [Violation]
    var metrics: [String: Double]
    var steps: Int
}

let dir = URL(fileURLWithPath: out)
try FileManager.default.createDirectory(at: dir.appendingPathComponent("repro"), withIntermediateDirectories: true)
var results: [RunResult] = []
var firstByKind: [String: Scenario] = [:]
let started = Date()
for i in 0..<runs {
    let s = Generator.scenario(seed: seed + UInt64(i), steps: steps)
    let r = Runner(s)
    r.run()
    results.append(RunResult(seed: s.seed, violations: r.violations, metrics: r.metrics, steps: r.stepsRun))
    if let v = r.violations.first, firstByKind[v.kind] == nil { firstByKind[v.kind] = s }
}
try encoder.encode(results).write(to: dir.appendingPathComponent("report.json"))

var md = "# Hindola simulation\n\n"
md += "\(runs) scenarios x up to \(steps) steps, seeds \(seed)-\(seed + UInt64(runs) - 1), \(String(format: "%.0f", Date().timeIntervalSince(started))) s.\n\n"
let failed = results.filter { !$0.violations.isEmpty }
md += "Clean: \(runs - failed.count). Failed: \(failed.count).\n\n"
var counts: [String: Int] = [:]
for r in failed { counts[r.violations[0].kind, default: 0] += 1 }
md += "| Rule broken first | Runs |\n|---|---|\n"
for (k, n) in counts.sorted(by: { $0.value > $1.value }) { md += "| \(k) | \(n) |\n" }
let sets = results.map { $0.metrics["maxFrameSetsPerRender"] ?? 0 }
md += "\nMost window moves in one frame: \(Int(sets.max() ?? 0)).\n\n## Shortest reproductions\n\n"
for (kind, s) in firstByKind.sorted(by: { $0.key < $1.key }) {
    let small = Generator.shrink(s, kind: kind)
    let file = "repro/\(kind)-seed\(s.seed).json"
    try encoder.encode(small).write(to: dir.appendingPathComponent(file))
    let r = Runner(small)
    r.run()
    let v = r.violations.first { $0.kind == kind }
    md += "### \(kind) (seed \(s.seed), \(small.steps.count) steps)\n\n"
    md += "- \(v?.detail ?? "did not reproduce after shrinking")\n- display config \(small.displayConfig), loop \(small.loop), animate \(small.animate), start apps \(small.startApps)\n"
    md += "- steps: " + small.steps.map { "\($0)" }.joined(separator: " → ") + "\n- replay: `hindola-sim --replay \(out)/\(file)`\n\n"
}
try md.write(to: dir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
print(md)
