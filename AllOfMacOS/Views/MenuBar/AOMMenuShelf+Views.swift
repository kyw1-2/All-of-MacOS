import AppKit
import SwiftUI
import ApplicationServices
import Combine

// 7.27: the SwiftUI views of AOMMenuShelf.swift, moved out of Services/ so the
// service code holds no UI.

struct AOMMenuShelfView: View {
    @ObservedObject var controller: AOMMenuShelfController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Menu Bar Shelf", systemImage: "rectangle.topthird.inset.filled")
                    .font(AOMFont.section)
                Spacer()
                Button { controller.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh menu bar items")
                Button { controller.dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .help("Close shelf")
            }
            TextField("Search app or menu bar item", text: $controller.query)
                .textFieldStyle(.roundedBorder)
            Toggle("Open the Bar when the pointer rests at the top center", isOn: $controller.hoverEnabled)
                .font(AOMFont.caption)
                .toggleStyle(.switch)
            Divider()
            if controller.loading {
                ProgressView("Checking menu bar items…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !AXIsProcessTrusted() {
                VStack(spacing: 9) {
                    Text(controller.message ?? "Accessibility is required.")
                    Button("Request Accessibility Permission") { controller.requestPermission() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if controller.visibleItems.isEmpty {
                Text(controller.message ?? "No items match your search.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(controller.visibleItems) { item in
                            HStack(spacing: 8) {
                                Button { controller.activate(item) } label: {
                                    HStack(spacing: 9) {
                                        MenuBarItemGlyph(item: item, size: 20)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.displayName).lineLimit(1)
                                            Text([item.group, item.detail, item.ownerName].compactMap { $0 }.joined(separator: " · ")).font(AOMFont.caption)
                                                .foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }.buttonStyle(.plain)
                                Button { controller.togglePinned(item) } label: {
                                    Image(systemName: controller.pinned.contains(item.pinKey) ? "star.fill" : "star")
                                }
                                .buttonStyle(.borderless)
                                .help(controller.pinned.contains(item.pinKey) ? "Unpin item" : "Pin in shelf")
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: AOMCraftRadius.control, style: .continuous))
                        }
                    }
                }
            }
            if controller.appsLeft > 0, let message = controller.message, !controller.loading {
                Text(message).font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
            }
            Divider()
            Text("Third-party icons stay in their original macOS positions. AOM does not forcibly move them.")
                .font(AOMFont.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 550, height: 398)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
