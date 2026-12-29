import SwiftUI
import PhotosUI
import WidgetKit

@main
struct ClearWidgetApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: UIImage? = SharedStore.loadPhoto()
    @State private var message = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("照片小组件") {
                    if let photo {
                        Image(uiImage: photo)
                            .resizable().scaledToFill()
                            .frame(height: 180).clipped().cornerRadius(12)
                    } else {
                        Text("还没选图片，选一张做小组件背景")
                            .foregroundStyle(.secondary)
                    }
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("选图片", systemImage: "photo.on.rectangle")
                    }
                    if !message.isEmpty {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("怎么加到桌面") {
                    Text("1. 回桌面长按空白处，点左上角 +")
                    Text("2. 搜「透明小组件」，选大小添加")
                    Text("3. 长按小组件点「编辑小组件」，选样式：倒计时 / 照片 / 快捷方式 / 时钟")
                    Text("4. 透明开关打开，小组件直接透出壁纸")
                }
                Section("快捷方式") {
                    Text("快捷方式样式里点图标直接跳：抖音、微信、网易云、Muse 等。编辑小组件时可换组合。")
                }
                Section("说明") {
                    Text("照片存在 App Group 共享区。签名时请保留 Entitlements 里的 App Group，否则照片小组件读不到图，其他样式不受影响。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("透明小组件")
            .onChange(of: pickerItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        photo = image
                        if SharedStore.savePhoto(image) {
                            message = "已保存，回桌面看照片小组件"
                        } else {
                            message = "保存失败：签名时没保留 App Group，照片传不到小组件"
                        }
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                }
            }
        }
    }
}
