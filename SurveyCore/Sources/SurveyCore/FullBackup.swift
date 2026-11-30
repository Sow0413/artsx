import Foundation

/// 丸ごとの控え。毎回新しいフォルダ（バックアップ_日付_時刻）に、座標簿・観測・器械設定・生データを置き、
/// sha256 の目録（目録.txt＝PC で `sha256sum -c 目録.txt` がそのまま通る形）を添える。上書きしない。
public enum FullBackup {
    public static let jsonName = "バックアップ.json"
    public static let manifestName = "目録.txt"

    public struct Summary: Equatable, Sendable {
        public var folder: URL
        public var points: Int
        public var observations: Int
        public var rawFiles: Int
    }

    public static func folderName(date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let p = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "バックアップ_%04d%02d%02d_%02d%02d%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0, p.hour ?? 0, p.minute ?? 0, p.second ?? 0)
    }

    /// projectsRoot の全現場と、渡された観測（端末の観測ログ全部）、Documents/raw/<現場>/ の生データを控える。
    public static func write(
        projectsRoot: URL,
        observations: [FieldObservation],
        documents: URL,
        into parent: URL,
        date: Date = Date(),
        timeZone: TimeZone = .current
    ) throws -> Summary {
        let manager = FileManager.default
        var folder = parent.appendingPathComponent(folderName(date: date, timeZone: timeZone), isDirectory: true)
        var suffix = 2
        while manager.fileExists(atPath: folder.path) {            // 同じ秒に2回押しても前の控えを消さない
            folder = parent.appendingPathComponent(folderName(date: date, timeZone: timeZone) + "_\(suffix)", isDirectory: true)
            suffix += 1
        }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)

        let projects = (try? ProjectStore.list(at: projectsRoot)) ?? []
        let names = Set(projects.map(\.name))
        var items: [BasicBackup.Item] = []
        var files: [BasicBackup.FileEntry] = []
        var rawCount = 0
        for project in projects {
            let mine = observations.filter { $0.projectName == project.name }
            let instrument = ProjectStore.instrumentSaved(projectName: project.name, at: projectsRoot)
                ? ProjectStore.loadInstrument(projectName: project.name, at: projectsRoot) : nil
            items.append(BasicBackup.Item(
                project: project,
                points: ProjectStore.coordinateBookEntries(projectName: project.name, at: projectsRoot),
                observations: mine,
                instrument: instrument
            ))
        }
        // 生データは現場の有る無しに関わらず全部（raw/ 直下の古い物、現場を消した後の物も）。
        let rawRoot = documents.appendingPathComponent("raw", isDirectory: true)
        let subfolders = ((try? manager.contentsOfDirectory(at: rawRoot, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for source in [rawRoot] + subfolders {
            let raw = SiteScope.rawFiles(in: source)
            let prefix = source == rawRoot ? "raw" : "raw/\(source.lastPathComponent)"
            for file in raw.ubx + raw.sidecars {
                let relative = "\(prefix)/\(file.lastPathComponent)"
                let destination = folder.appendingPathComponent(relative)
                try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.copyItem(at: file, to: destination)
                let data = try Data(contentsOf: destination)
                files.append(.init(path: relative, bytes: data.count, sha256: SHA256.hex(data)))
                if file.pathExtension.lowercased() == "ubx" { rawCount += 1 }
            }
        }
        let unknown = observations.filter { $0.projectName == nil || !names.contains($0.projectName!) }
        let backup = BasicBackup(
            format: BasicBackup.fullFormat,
            projects: items,
            siteUnknownObservations: unknown.isEmpty ? nil : unknown,
            files: files
        )
        guard let json = backup.data() else { throw ProjectStoreError.unreadable }
        try json.write(to: folder.appendingPathComponent(jsonName), options: .atomic)
        var lines = ["\(SHA256.hex(json))  \(jsonName)"]
        lines += files.map { "\($0.sha256)  \($0.path)" }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: folder.appendingPathComponent(manifestName), options: .atomic)
        return Summary(
            folder: folder,
            points: items.reduce(0) { $0 + $1.points.count },
            observations: observations.count,
            rawFiles: rawCount
        )
    }

    /// 目録どおりかを確かめる。欠けた・化けたファイルの名前を返す（空なら全部そろっている）。
    public static func verify(folder: URL) -> [String] {
        guard let text = try? String(contentsOf: folder.appendingPathComponent(manifestName), encoding: .utf8) else { return [manifestName] }
        var bad: [String] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let path = parts[1].trimmingCharacters(in: .whitespaces)
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(path)), SHA256.hex(data) == parts[0] else {
                bad.append(path)
                continue
            }
        }
        return bad
    }

    /// 控えの観測のうち、まだ端末に無い物（id で見る）。戻す時に観測ログへ足す。
    public static func missingObservations(in backup: BasicBackup, existing: Set<UUID>) -> [FieldObservation] {
        let all = backup.projects.flatMap { $0.observations ?? [] } + (backup.siteUnknownObservations ?? [])
        return all.filter { !existing.contains($0.id) }
    }
}
