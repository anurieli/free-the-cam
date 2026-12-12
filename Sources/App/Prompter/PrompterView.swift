import SwiftUI

/// The script. With `overlay` the background is clear, and the caller draws the dark band.
/// Only the text box for editing takes keyboard focus: the window's key monitor owns the hotkeys.
struct PrompterView: View {
    @ObservedObject var model: PrompterModel
    let overlay: Bool
    @ObservedObject private var maker = AppModel.shared.scriptMaker

    var body: some View {
        VStack(spacing: 0) {
            ScriptProblemLine(maker: maker, app: .shared)
            // While a script is being written the panel shows that instead; the open script is not touched.
            if maker.writingScript, model.draft == nil {
                GeneratingScript(maker: maker)
            } else {
                content
            }
        }
        .background(overlay ? Color.clear : Color(white: 0.06))
        .focusable(false)
        .focusEffectDisabled()
    }

    private var content: some View {
        Group {
            if let draft = model.draft {
                ScriptTextBox(draft: draft, size: model.fontSize) { [weak draft] keep in
                    if let draft, draft === AppModel.shared.prompter.draft { AppModel.shared.endScriptEdit(keep: keep) }
                }
                .id(ObjectIdentifier(draft))
            } else if let lines = model.script?.lines, !lines.isEmpty {
                VStack(spacing: 0) {
                    if let url = model.script?.url, let made = AppModel.shared.scriptMaker.made(url) {
                        ScriptRatingBar(model: .shared, script: url, made: made).id(url)
                    }
                    GeometryReader { geo in
                        scroller(lines, size: geo.size)
                    }
                }
            } else {
                VStack(spacing: 14) {
                    Text("Type or paste your script here, or open a file.").font(.title3)
                    Button("Open a file...") { AppModel.shared.openScript() }.howTo("Open Script")
                    Text("Don't need one? Press T to hide this.").font(.callout)
                }
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { AppModel.shared.editScript() }
            }
        }
    }

    private func scroller(_ lines: [String], size: CGSize) -> some View {
        // Where the top of the current line sits.
        let anchor = overlay ? min(20, size.height * 0.1) : size.height * 0.2
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: model.fontSize * 0.45) {
                    ForEach(lines.indices, id: \.self) { i in
                        row(lines[i], index: i)
                    }
                }
                .padding(.horizontal, overlay ? 20 : 24)
                // Lets the last line scroll all the way up to the anchor.
                .padding(.bottom, size.height)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // scrollTo(.top) stops below this inset, while past lines still show inside it.
            .safeAreaPadding(.top, anchor)
            .clipped()
            .onAppear { settle(proxy) }
            .onChange(of: model.currentLine) { _, line in
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(Marker(line: line), anchor: .top) }
            }
            .onChange(of: model.rewinds) { _, _ in settle(proxy) }
            .onChange(of: model.fontSize) { _, _ in settle(proxy) }
            .onChange(of: size) { _, _ in settle(proxy) }
            .onChange(of: lines) { _, _ in settle(proxy) }
        }
    }

    private func row(_ text: String, index: Int) -> some View {
        Text(text)
            .font(.system(size: model.fontSize, weight: .semibold))
            .foregroundStyle(color(index))
            .shadow(color: .black.opacity(overlay ? 0.8 : 0), radius: 3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { AppModel.shared.editScript(at: index) }
            .onTapGesture { model.jump(to: index, how: .click) }
            .accessibilityAddTraits(index == model.currentLine ? [.isButton, .isSelected] : .isButton)
            .animation(.easeInOut(duration: 0.2), value: model.currentLine)
            .id(Marker(line: index))
    }

    private func color(_ index: Int) -> Color {
        if index == model.currentLine { return .white }
        return .white.opacity(index < model.currentLine ? 0.22 : 0.55)
    }

    /// Re-seat the current line without animation, once the new layout is in place.
    private func settle(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async { proxy.scrollTo(Marker(line: model.currentLine), anchor: .top) }
    }

    private struct Marker: Hashable { let line: Int }
}

/// In place of the script while one is being written: what is happening, and a way to stop it.
private struct GeneratingScript: View {
    @ObservedObject var maker: ScriptMaker

    var body: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.regular)
            Text("Generating script...").font(.title3)
            if let step = maker.working { Text(step).font(.callout).foregroundStyle(.white.opacity(0.5)) }
            Button("Cancel") { maker.cancel() }.padding(.top, 4)
        }
        .foregroundStyle(.white.opacity(0.85))
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

/// Why the last script wasn't written, at the top of the script panel, while the sheet is closed.
/// Try Again opens the sheet with everything still filled in. It clears on Dismiss, on the next Generate, or when the sheet opens.
private struct ScriptProblemLine: View {
    @ObservedObject var maker: ScriptMaker
    @ObservedObject var app: AppModel

    var body: some View {
        if let problem = maker.problem, !maker.writingScript, !app.showGenerate {
            VStack(alignment: .leading, spacing: 6) {
                Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Try Again") { app.generateScript() }
                    Button("Dismiss") { maker.problem = nil }
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.black.opacity(0.7))
        }
    }
}
