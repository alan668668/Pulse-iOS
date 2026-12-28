import SwiftUI
import UIKit

struct ReportButton:View {
    let text:String
    var title="生成报告图片"
    @State private var preview=false
    var body:some View {
        Button { preview=true } label: {
            Label(title,systemImage:"photo.on.rectangle.angled")
        }.buttonStyle(.bordered)
        .sheet(isPresented:$preview) { ReportPreview(text:text) }
    }
}

private struct Artwork:View {
    let title:String
    let rows:[String]
    let current:Int
    let total:Int
    let masked:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Image(systemName:"waveform.path.ecg").font(.title)
                Text("P U L S E").font(.headline.weight(.heavy))
                Spacer()
                Text("NETWORK    /    02.2").font(.caption.monospaced())
            }.foregroundStyle(.mint)
            Text(title).font(.title3.bold()).fixedSize(horizontal:false,vertical:true)
            Rectangle().fill(.mint).frame(width:48,height:3)
            VStack(alignment:.leading,spacing:0) {
                ForEach(Array(rows.enumerated()),id:\.offset) { index,row in
                    HStack(alignment:.firstTextBaseline,spacing:9) {
                        Text(String(format:"%02d",index+1)).font(.caption2.monospaced()).foregroundStyle(.mint)
                        Text(row).font(.system(size:14,weight:.medium,design:.rounded))
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.vertical,10).padding(.horizontal,12)
                    .background(Color.white.opacity(index.isMultiple(of:2) ? 0.085 : 0.035))
                }
            }.clipShape(RoundedRectangle(cornerRadius:16))
            HStack {
                Text(masked ? "地址已尝试隐藏 · 仅供参考" : "含原始地址 · 仅供参考")
                Spacer()
                Text("\(current) / \(total)").monospacedDigit()
            }.font(.caption).foregroundStyle(.white.opacity(0.72))
        }
        .padding(22).frame(width:408,alignment:.leading)
        .foregroundStyle(.white)
        .background(LinearGradient(colors:[Color(red:0.02,green:0.24,blue:0.27),
                                           Color(red:0.03,green:0.07,blue:0.13)],
                                   startPoint:.topLeading,endPoint:.bottomTrailing))
        .environment(\.colorScheme,.dark).environment(\.dynamicTypeSize,.medium)
    }
}

private struct ReportPreview:View {
    let text:String
    @Environment(\.dismiss) private var dismiss
    @State private var masked=true
    @State private var images=[UIImage]()
    @State private var error=false
    @State private var sharing=false
    @MainActor private func render() {
        let raw=masked ? ReportLayout.masked(text) : text
        let lines=raw.split(whereSeparator:\.isNewline).map(String.init)
        let pages=ReportLayout.pages(Array(lines.dropFirst()))
        images=[]
        var output=[UIImage]()
        for (index,page) in pages.enumerated() {
            let art=Artwork(title:lines.first ?? "检测报告",rows:page,current:index+1,total:pages.count,masked:masked)
            let renderer=ImageRenderer(content:art)
            renderer.scale=2
            guard let image=renderer.uiImage else { error=true;return }
            output.append(image)
        }
        images=output
        error=false
    }
    var body:some View {
        NavigationStack {
            VStack(spacing:12) {
                Toggle("隐藏常见 IP 和域名",isOn:$masked)
                Text("请检查图片中的地区、运营商及其他可识别信息，再选择分享或保存到文件。")
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    if error { Text("图片渲染失败，请使用原始文本分享。").foregroundStyle(.orange) }
                    ForEach(images.indices,id:\.self) { i in
                        Image(uiImage:images[i]).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius:18))
                    }
                }
                Button { sharing=true } label: {
                    Label("分享报告 · \(images.count) 张",systemImage:"square.and.arrow.up")
                        .frame(maxWidth:.infinity).padding(.vertical,7)
                }.buttonStyle(.borderedProminent).disabled(images.isEmpty)
                .popover(isPresented: $sharing, attachmentAnchor: .rect(.bounds)) {
                    SharePictures(images: images).presentationCompactAdaptation(.sheet)
                }
            }
            .padding().navigationTitle("报告预览").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .onChange(of:masked,initial:true) { _,_ in render() }
        }
    }
}

private struct SharePictures:UIViewControllerRepresentable {
    let images:[UIImage]
    func makeUIViewController(context:Context) -> UIActivityViewController {
        UIActivityViewController(activityItems:images,applicationActivities:nil)
    }
    func updateUIViewController(_ uiViewController:UIActivityViewController,context:Context) {}
}
