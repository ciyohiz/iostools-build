import SwiftUI
import UIKit

struct MoInkGalleryView: View {
    @EnvironmentObject var store: MoInkStore
    @State private var pendingDelete: DeleteTarget?
    var embedded: Bool = false

    private struct DeleteTarget: Identifiable {
        let id: Int
    }

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    init(embedded: Bool = false) {
        self.embedded = embedded
    }

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                ScrollView {
                    content
                }
                .background(MoInkTheme.paper.edgesIgnoringSafeArea(.all))
                .navigationTitle("图库")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onAppear { store.refreshGallery() }
        .alert(item: $pendingDelete) { target in
            Alert(title: Text("删除这张图？"),
                  message: Text("只清图库槽位，不会擦除整块 flash。"),
                  primaryButton: .destructive(Text("删除")) {
                      store.deleteGallery(slot: target.id)
                  },
                  secondaryButton: .cancel())
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let items = store.carousel?.items, !items.isEmpty {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(items) { item in
                        card(item)
                    }
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 38))
                        .foregroundColor(MoInkTheme.accent)
                    Text(store.carousel == nil ? "正在读取图库…" : "图库是空的")
                        .font(.system(size: 14))
                        .foregroundColor(MoInkTheme.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 50)
            }
            if !embedded, !store.message.isEmpty {
                Text(store.message)
                    .font(.system(size: 12))
                    .foregroundColor(store.lastError == nil ? MoInkTheme.muted : .red)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .padding(embedded ? 0 : 14)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("设备图库")
                    .font(.system(size: embedded ? 18 : 22, weight: .bold))
                    .foregroundColor(MoInkTheme.ink)
                if let c = store.carousel {
                    Text("\(c.count ?? 0) / \(c.slots ?? 0) 张 · 当前第 \(c.cur ?? 0) 张")
                        .font(.system(size: 12))
                        .foregroundColor(MoInkTheme.muted)
                }
            }
            Spacer()
            Button {
                store.refreshGallery()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .foregroundColor(MoInkTheme.accent)
            }
        }
    }

    private func card(_ item: MoInkCarouselItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(MoInkTheme.card)
                if let image = thumbnail(item) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 26))
                        .foregroundColor(MoInkTheme.muted)
                }
            }
            .frame(height: 150)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(
                store.carousel?.cur == item.slot ? MoInkTheme.accent : MoInkTheme.line,
                lineWidth: store.carousel?.cur == item.slot ? 2 : 1
            ))

            HStack {
                Text("第 \(item.slot) 张")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(MoInkTheme.ink)
                if store.carousel?.cur == item.slot {
                    Text("当前")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(MoInkTheme.accent)
                        .cornerRadius(4)
                }
                Spacer()
                Text(item.len.map { "\($0 / 1024) KB" } ?? "")
                    .font(.system(size: 10))
                    .foregroundColor(MoInkTheme.muted)
            }

            HStack(spacing: 8) {
                Button("显示") { store.showGallery(slot: item.slot) }
                    .buttonStyle(MoInkSecondaryButtonStyle())
                    .disabled(store.busy)
                Button("删除") { pendingDelete = DeleteTarget(id: item.slot) }
                    .buttonStyle(MoInkSecondaryButtonStyle())
                    .foregroundColor(.red)
                    .disabled(store.busy)
            }
        }
        .padding(10)
        .background(MoInkTheme.card)
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MoInkTheme.line, lineWidth: 1))
    }

    private func thumbnail(_ item: MoInkCarouselItem) -> UIImage? {
        guard let text = item.data, !text.isEmpty else { return nil }
        if item.fmt == 2, let data = Data(base64Encoded: text) {
            return UIImage(data: data)
        }
        if item.fmt == 1, let w = item.w, let h = item.h {
            return MoInkFrameThumbnail.image(base64: text, width: w, height: h)
        }
        return nil
    }
}

