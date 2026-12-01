import SwiftUI

@MainActor
final class MobileTeleprompterModel: ObservableObject {
    @Published var text = "Metninizi buraya yazın. Kayıt başladığında teleprompter'ı oynatın ve kameraya bakarak okuyun."
    @Published var speed = 34.0
    @Published var fontSize = 34.0
    @Published var isPlaying = false
    @Published var offset = 0.0
    private var timer: Timer?

    func toggle() {
        isPlaying.toggle()
        isPlaying ? startTimer() : stopTimer()
    }

    func restart() {
        offset = 0
        if isPlaying { startTimer() }
    }

    func pause() {
        isPlaying = false
        stopTimer()
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                self.offset += self.speed / 60
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

struct MobileTeleprompterView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var camera = MobileCameraRecorder()
    @StateObject private var prompter = MobileTeleprompterModel()
    @State private var isEditing = false

    var body: some View {
        ZStack {
            if let session = camera.session {
                MobileCameraPreview(session: session)
                    .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
            }

            LinearGradient(colors: [.black.opacity(0.72), .clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            GeometryReader { proxy in
                Text(prompter.text)
                    .font(.system(size: prompter.fontSize, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineSpacing(prompter.fontSize * 0.3)
                    .padding(.horizontal, 28)
                    .frame(width: proxy.size.width)
                    .offset(y: proxy.size.height * 0.48 - prompter.offset)
                    .animation(.linear(duration: 1 / 60), value: prompter.offset)
            }
            .clipped()
            .allowsHitTesting(false)

            VStack {
                HStack {
                    Menu {
                        ForEach(camera.cameras) { device in
                            Button(device.name) { camera.selectCamera(device.id) }
                                .disabled(!camera.canSelectCamera)
                        }
                        if !camera.pendingRecordings.isEmpty {
                            Divider()
                            Menu("Bekleyen kayıtlar") {
                                ForEach(camera.pendingRecordings) { recording in
                                    Menu(recording.date.formatted(.dateTime.day().month().hour().minute())) {
                                        Button("Fotoğraflar'a yeniden kaydet") { camera.retrySaving(recording) }
                                            .disabled(camera.isSaving || camera.isRecording)
                                        ShareLink(item: recording.url) {
                                            Label("Videoyu paylaş", systemImage: "square.and.arrow.up")
                                        }
                                        .disabled(camera.isSaving)
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("Kamera", systemImage: "camera.rotate.fill")
                    }
                    Spacer()
                    Text(camera.status).font(.caption).lineLimit(1)
                    Button { isEditing = true } label: { Image(systemName: "pencil") }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: Capsule())
                Spacer()
                HStack(spacing: 24) {
                    Button { prompter.restart() } label: { Image(systemName: "backward.end.fill") }
                    Button { prompter.toggle() } label: {
                        Image(systemName: prompter.isPlaying ? "pause.fill" : "play.fill")
                            .frame(width: 54, height: 54)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Button { camera.toggleRecording() } label: {
                        Image(systemName: camera.isRecording ? "stop.fill" : "record.circle")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(camera.isRecording ? .red : .white)
                    }
                    .disabled(!camera.canToggleRecording)
                }
                .font(.title3.bold())
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .padding()
        }
        .task { camera.prepare() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                camera.suspend()
                prompter.pause()
            } else if phase == .active {
                camera.prepare()
            }
        }
        .onDisappear {
            camera.suspend()
            prompter.pause()
        }
        .sheet(isPresented: $isEditing) {
            NavigationStack {
                Form {
                    Section("Metin") { TextEditor(text: $prompter.text).frame(minHeight: 220) }
                    Section("Okuma") {
                        Slider(value: $prompter.speed, in: 12...90) { Text("Hız") }
                        Slider(value: $prompter.fontSize, in: 22...64) { Text("Yazı boyutu") }
                    }
                }
                .navigationTitle("Teleprompter")
                .toolbar { Button("Bitti") { isEditing = false } }
            }
        }
    }
}
