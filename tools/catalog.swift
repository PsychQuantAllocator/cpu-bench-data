#!/usr/bin/env swift
import Foundation

struct Invalid: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}
let keys: Set<String> = ["schema", "workload", "compiler", "sample", "cpu", "os", "arch",
                         "visible", "quota", "cpu_max", "experiment", "allowed", "threads", "steps", "elapsed_ns"]
struct Measurement: Decodable {
    let schema: Int, workload: String, compiler: String, sample: String
    let cpu: String, os: String, arch: String, visible: Int, quota: Double?, cpu_max: String?
    let experiment: String, allowed: String, threads: Int, steps: Int, elapsed_ns: [Int]
    var hardware: String {
        [cpu,os,arch,String(visible),quota.map { String($0) } ?? "unknown",cpu_max ?? "unknown"].joined(separator: "|")
    }
    var group: String {
        [workload,compiler,hardware,experiment,allowed,String(threads),String(steps)].joined(separator: "|")
    }
    func validate() throws {
        func match(_ text: String, _ pattern: String) -> Bool {
            text.range(of: "^" + pattern + "\\z", options: .regularExpression) != nil
        }
        guard schema == 1, workload == "logistic-f64-v1",
              match(compiler, #"swift-[0-9]+\.[0-9]+\.[0-9]+-O"#),
              match(sample, #"[A-Z]{1,3}"#),
              match(cpu, #"(Apple M|AMD EPYC |Intel Xeon )[A-Za-z0-9 -]{1,55}"#),
              match(os, #"(macOS|Debian|Ubuntu|Linux)-[0-9]{1,3}"#),
              ["arm64","x86_64"].contains(arch), (1...8192).contains(visible),
              quota.map({ $0 > 0 && $0 <= 8192 }) ?? true,
              ["scale","pin","grid","affinity"].contains(experiment),
              (1...600).contains(threads), steps == (experiment == "pin" ? 120000000 : 600000000),
              (3...1000).contains(elapsed_ns.count), elapsed_ns.allSatisfy({ $0 > 0 && $0 < 86_400_000_000_000 })
        else { throw Invalid("欄位格式或數值不符規格") }
        if let cpu_max {
            guard match(cpu_max, #"(max|[1-9][0-9]{0,11}) [1-9][0-9]{0,11}"#) else { throw Invalid("cpu.max 格式不符") }
            let parts = cpu_max.split(separator:" ")
            if let amount = Double(parts[0]), let period = Double(parts[1]) {
                guard let quota, quota <= amount / period + 1e-9 else { throw Invalid("CPU 配額超過 cpu.max") }
            }
        }
        if allowed == "os" {
            guard experiment == "scale" else { throw Invalid("未指定 CPU 集合只能用於 scale") }
        } else {
            guard match(allowed, #"[0-9]{1,4}(-[0-9]{1,4})?"#) else { throw Invalid("無效的 CPU 集合") }
            let a = allowed.split(separator: "-").compactMap { Int($0) }
            guard let first = a.first, let last = a.last, first <= last, last < visible,
                  experiment != "pin" || (threads == 1 && a.count == 1),
                  experiment != "scale" || (first == 0 && last == visible - 1)
            else { throw Invalid("CPU 集合與測試條件不符") }
        }
    }
}

func median(_ values: [Double]) -> Double {
    let v = values.sorted()
    return (v[(v.count - 1) / 2] + v[v.count / 2]) / 2
}

func build() throws {
    let fm = FileManager.default
    let batches = try fm.contentsOfDirectory(atPath:"measurements").filter { $0.hasSuffix(".jsonl") }.sorted()
    guard !batches.isEmpty else { throw Invalid("沒有量測批次") }
    var rows: [String: Measurement] = [:], medians: [String: [Double]] = [:]
    var fastest = [String:Int]()
    var counts: [String:Int] = [:], seen = Set<String>(), machines: [String:String] = [:]
    for file in batches {
        guard file.range(of: #"^[0-9]{4}\.jsonl\z"#, options: .regularExpression) != nil else { throw Invalid("無效的批次名稱") }
        let content = try String(contentsOfFile:"measurements/" + file, encoding:.utf8)
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Invalid("批次不可空白") }
        for (index, line) in content.split(whereSeparator: \.isNewline).enumerated() {
            do {
                let data = Data(line.utf8)
                guard let dict = try JSONSerialization.jsonObject(with: data) as? [String:Any],
                      Set(dict.keys) == keys else { throw Invalid("缺少欄位或包含禁止公開的欄位") }
                let m = try JSONDecoder().decode(Measurement.self, from:data)
                try m.validate()
                let sample = file + "|" + m.sample
                if let prior = machines[sample], prior != m.hardware { throw Invalid("同一代號出現不同環境") }
                machines[sample] = m.hardware
                guard seen.insert(sample + "|" + m.group).inserted else { throw Invalid("同一樣本與配置不可重複") }
                rows[m.group] = m
                medians[m.group,default:[]].append(median(m.elapsed_ns.map(Double.init)))
                fastest[m.group] = min(fastest[m.group] ?? Int.max, m.elapsed_ns.min()!)
                counts[m.group,default:0] += m.elapsed_ns.count
            } catch { throw Invalid("\(file) 第 \(index+1) 列：\(error)") }
        }
    }
    var output = Data()
    for id in rows.keys.sorted() {
        let m = rows[id]!, samples = medians[id]!, center = median(samples)
        let record: [String:Any] = [
            "schema":m.schema, "workload":m.workload, "compiler":m.compiler,
            "cpu":m.cpu, "arch":m.arch, "os":m.os, "visible":m.visible,
            "quota": m.quota as Any? ?? NSNull(), "experiment":m.experiment,
            "cpu_max": m.cpu_max as Any? ?? NSNull(), "best_ns":fastest[id]!,
            "allowed":m.allowed, "threads":m.threads, "steps":m.steps, "samples":samples.count,
            "runs":counts[id]!, "median_ns":center, "min_median_ns":samples.min()!,
            "max_median_ns":samples.max()!, "mad_ns":median(samples.map { abs($0-center) })
        ]
        output.append(try JSONSerialization.data(withJSONObject:record,options:[.sortedKeys,.withoutEscapingSlashes]))
        output.append(10)
    }
    let url = URL(fileURLWithPath:"profiles.jsonl")
    switch Array(CommandLine.arguments.dropFirst()) {
    case ["--check"]:
        guard try Data(contentsOf:url) == output else { throw Invalid("摘要與量測檔不一致，請重建") }
    case []: try output.write(to:url,options:.atomic)
    default: throw Invalid("swift tools/catalog.swift [--check]")
    }
    print("\(machines.count) 個環境樣本，\(seen.count) 組量測，\(counts.values.reduce(0,+)) 次計時，\(rows.count) 個摘要。")
}

do { try build() } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }

