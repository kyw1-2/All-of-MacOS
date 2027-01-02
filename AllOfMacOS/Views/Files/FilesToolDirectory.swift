import AOMCore
import SwiftUI

/// A task-first directory of the actual file tools. One catalog, not a
/// hand-picked set of four giant cards plus an undiscoverable long menu.
struct FilesToolDirectory: View {
    @ObservedObject var model: FileToolsModel
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    struct Entry: Identifiable {
        let tool: FileToolsModel.Tool
        let title: String
        let symbol: String
        var keywords = ""
        var id: FileToolsModel.Tool { tool }
        init(_ tool: FileToolsModel.Tool, _ title: String, _ symbol: String, _ keywords: String = "") {
            self.tool = tool; self.title = title; self.symbol = symbol; self.keywords = keywords
        }
    }

    struct Group: Identifiable {
        let title: String
        let tools: [Entry]
        var id: String { title }
        init(_ title: String, _ tools: [Entry]) { self.title = title; self.tools = tools }
    }

    static let groups: [Group] = [
        .init("PDF", [
            .init(.pdfMerge, "Merge PDFs…", "doc.on.doc", "combine 합치기 병합"),
            .init(.pdfCompress, "Compress PDF…", "arrow.down.right.and.arrow.up.left", "reduce 압축 용량"),
            .init(.pdfSplit, "Split PDF…", "doc.on.clipboard", "분할"),
            .init(.pdfExtract, "Extract Pages…", "doc.badge.arrow.up", "페이지 추출"),
            .init(.pdfRemove, "Remove Pages…", "minus.square", "페이지 삭제"),
            .init(.pdfRotate, "Rotate Pages…", "rotate.right", "회전"),
            .init(.pdfReorder, "Reorder Pages…", "arrow.up.arrow.down", "정렬 순서"),
            .init(.imagesToPDF, "Images to PDF…", "photo.on.rectangle", "사진 변환"),
            .init(.pdfToImages, "PDF to Images…", "photo", "이미지 그림 변환"),
            .init(.pdfProtect, "Add PDF Password…", "lock", "암호"),
            .init(.pdfUnlock, "Remove PDF Password…", "lock.open", "암호 제거"),
            .init(.pdfPageNumbers, "Add Page Numbers…", "number", "페이지 번호"),
            .init(.pdfCompare, "Compare Two PDFs…", "rectangle.split.2x1", "비교")
        ]),
        .init("Archives & Folders", [
            .init(.zipExtract, "Extract from ZIP…", "archivebox", "unzip 압축 풀기"),
            .init(.archives, "Archives (7z, RAR, tar, Protected ZIP)…", "archivebox.fill", "압축 파일"),
            .init(.fileCompare, "Compare Files…", "rectangle.split.2x1", "diff 비교"),
            .init(.folderCompare, "Compare Folders…", "folder", "폴더 비교"),
            .init(.dualPane, "Two-Pane Browser…", "rectangle.split.2x1", "파일 복사 이동"),
            .init(.remoteFiles, "Remote & Sync…", "network", "서버 동기화")
        ]),
        .init("Media", [
            .init(.convertImage, "Convert Image…", "photo", "사진 이미지 변환"),
            .init(.convertVideo, "Convert Video…", "film", "영상 동영상 변환"),
            .init(.convertMedia, "Convert Media (Formats & Presets)…", "photo.on.rectangle", "sound audio video 변환"),
            .init(.fitSize, "Fit to a Size…", "arrow.down.right.and.arrow.up.left", "용량 크기 압축"),
            .init(.pictureSteps, "Pictures as Steps…", "list.number", "스크린샷 그림 순서"),
            .init(.qrCode, "Make QR Code…", "qrcode", "QR 생성")
        ]),
        .init("Documents", [
            .init(.hangulText, "HWP to Text…", "doc.text", "한글 문서 텍스트"),
            .init(.excelCSV, "CSV for Excel…", "tablecells", "엑셀 한글 인코딩")
        ]),
        .init("File Information", [
            .init(.batchRename, "Batch Rename…", "character.cursor.ibeam", "이름 일괄 변경"),
            .init(.whatsUsing, "What's Using a File…", "doc.text.magnifyingglass", "사용중인 파일 프로세스"),
            .init(.fileHash, "File SHA-256…", "number", "hash 해시")
        ])
    ]

    static func matching(_ query: String) -> [Group] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return groups.compactMap { group in
            let matchesGroup = words.allSatisfy { group.title.localizedStandardContains(String($0)) }
            let tools = group.tools.filter { entry in
                // A complete category query may show the whole category,
                // but a task query must not borrow one word from the group
                // and inadvertently match a different operation.
                let text = entry.title + " " + entry.keywords
                return matchesGroup || words.allSatisfy { text.localizedStandardContains(String($0)) }
            }
            return tools.isEmpty ? nil : Group(group.title, tools)
        }
    }

    var body: some View {
        let found = Self.matching(query)
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            TextField("Find a file tool", text: $query)
                .aomSearchBox($query)
                .focused($searchFocused)
                .accessibilityLabel("Find a file tool by name or task")
                .onSubmit {
                    let entries = found.flatMap(\.tools)
                    if entries.count == 1 { model.run(entries[0].tool) }
                }
            if found.isEmpty {
                AOMEmptyState("No matching file tools", systemImage: "magnifyingglass",
                              message: "Try PDF, compare, rename, archive, or a file format.") {
                    Button("Show All File Tools") { query = ""; searchFocused = true }
                }
            } else {
                ForEach(found) { group in
                    AOMSection(group.title) {
                        ForEach(group.tools) { entry in toolRow(entry) }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File tools")
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { searchFocused = true })
    }

    private func toolRow(_ entry: Entry) -> some View {
        Button { model.run(entry.tool) } label: {
            HStack(spacing: AOMSpace.x3) {
                Image(systemName: entry.symbol)
                    .aomText(AOMFont.body, AOMColor.textGuide)
                    .frame(width: AOMIcon.hitArea)
                    .accessibilityHidden(true)
                Text(entry.title)
                    .aomText(AOMFont.body, AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: AOMSpace.x2)
                Image(systemName: "chevron.right").aomText(AOMFont.caption, AOMColor.textGuide)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: AOMSize.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .accessibilityLabel(entry.title)
        .accessibilityHint("Opens the tool or its file chooser")
    }
}

/// A named page section, without a supplementary promotional card.
struct FilesPart: View {
    let title: String
    let detail: String

    init(_ title: String, detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        AOMSectionTitle(title, detail: detail)
            .padding(.bottom, AOMSpace.titleGap - AOMSpace.sectionGap)
    }
}
