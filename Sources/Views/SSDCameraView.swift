import AVFoundation
import Combine
import SwiftUI
import UIKit

// MARK: - v5.2.4: съёмка фото и 4K-видео прямо на SSD
//
// Камера пишет в свою папку приложения (не в галерею iPhone), оттуда файл
// уходит в очередь UploadQueue и на SSD кусками. 4K включается, если камера
// и текущая сессия это умеют; иначе 1080p.

enum SSDCaptureMode: String, CaseIterable, Identifiable {
    case photo, video

    var id: String { rawValue }
    var title: String { self == .photo ? "Фото" : "Видео" }
    var icon: String { self == .photo ? "camera.fill" : "video.fill" }
}

// MARK: - Превью

private final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // swiftlint:disable:next force_cast
        layer as! AVCaptureVideoPreviewLayer
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
    }
}

// MARK: - Управление камерой

final class SSDCameraController: NSObject, ObservableObject {
    let session = AVCaptureSession()

    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private let queue = DispatchQueue(label: "agh.ssd.camera")

    @Published var ready = false
    @Published var denied = false
    @Published var recording = false
    @Published var seconds = 0
    @Published var error: String?
    @Published var is4K = false
    @Published var torchOn = false
    @Published var hasTorch = false
    @Published var captured = 0

    /// Максимальная длина ролика: 4K пишется ~200 МБ/мин, 20 минут — разумный потолок.
    private let maxSeconds = 20 * 60
    private var timer: Timer?

    var onPhoto: ((Data) -> Void)?
    var onVideo: ((URL) -> Void)?

    // MARK: Разрешения и запуск

    func start() {
        let videoStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let audioStatus = AVCaptureDevice.authorizationStatus(for: .audio)

        switch videoStatus {
        case .authorized:
            requestAudioIfNeeded(audioStatus)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                if granted {
                    DispatchQueue.main.async {
                        AVCaptureDevice.requestAccess(for: .audio) { _ in
                            DispatchQueue.main.async { self.configure() }
                        }
                    }
                } else {
                    DispatchQueue.main.async { self.denied = true }
                }
            }
        default:
            DispatchQueue.main.async { self.denied = true }
        }
    }

    /// Звук нужен только для видео, но просим сразу — иначе первый ролик будет немой.
    private func requestAudioIfNeeded(_ status: AVAuthorizationStatus) {
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { self.configure() }
            }
        } else {
            configure()
        }
    }

    private func configure() {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            for input in self.session.inputs {
                self.session.removeInput(input)
            }
            self.videoInput = nil
            self.audioInput = nil
            for output in self.session.outputs {
                self.session.removeOutput(output)
            }

            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video,
                                                      position: .back),
                  let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async {
                    self.error = "Камера недоступна"
                }
                return
            }
            self.session.addInput(input)
            self.videoInput = input
            DispatchQueue.main.async { self.hasTorch = device.hasTorch }

            if self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
                self.photoOutput.maxPhotoQualityPrioritization = .quality
            }
            if self.session.canAddOutput(self.movieOutput) {
                self.session.addOutput(self.movieOutput)
            }

            // Звук: только если микрофон разрешён — без него видео должно записываться.
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               let mic = AVCaptureDevice.default(for: .audio),
               let audio = try? AVCaptureDeviceInput(device: mic),
               self.session.canAddInput(audio) {
                self.session.addInput(audio)
                self.audioInput = audio
            }

            // 4K, если камера и сцена это позволяют; иначе 1080p.
            if self.session.canSetSessionPreset(.hd4K3840x2160) {
                self.session.sessionPreset = .hd4K3840x2160
                DispatchQueue.main.async { self.is4K = true }
            } else if self.session.canSetSessionPreset(.hd1920x1080) {
                self.session.sessionPreset = .hd1920x1080
                DispatchQueue.main.async { self.is4K = false }
            } else {
                self.session.sessionPreset = .high
                DispatchQueue.main.async { self.is4K = false }
            }

            self.session.commitConfiguration()

            // Телефон держим вертикально: сенсор смотрит боком, поэтому 90°.
            self.applyRotation()
            self.movieOutput.maxRecordedDuration = CMTime(seconds: Double(self.maxSeconds),
                                                          preferredTimescale: 600)

            if !self.session.isRunning {
                self.session.startRunning()
            }
            DispatchQueue.main.async { self.ready = true }
        }
    }

    private func applyRotation() {
        if let connection = self.movieOutput.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        if let connection = self.photoOutput.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    func stop() {
        stopTimer()
        queue.async {
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    // MARK: Фото

    func capturePhoto() {
        guard ready, !recording else { return }
        queue.async {
            let settings: AVCapturePhotoSettings
            if self.photoOutput.availablePhotoCodecTypes.contains(.jpeg) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings()
            }
            settings.flashMode = .off
            settings.photoQualityPrioritization = .quality
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    // MARK: Видео

    func toggleRecording() {
        guard ready else { return }
        queue.async {
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
                return
            }
            guard self.session.isRunning else {
                DispatchQueue.main.async { self.error = "Камера ещё не запустилась" }
                return
            }
            let name = "VIDEO_\(Int(Date().timeIntervalSince1970)).mov"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: url)
            self.applyRotation()
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.async {
                self.recording = true
                self.seconds = 0
                self.startTimer()
            }
        }
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.seconds += 1
                if self.seconds >= self.maxSeconds {
                    self.toggleRecording()
                }
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Вспышка-фонарик

    func toggleTorch() {
        guard let device = videoInput?.device, device.hasTorch else { return }
        queue.async {
            do {
                try device.lockForConfiguration()
                let on = device.torchMode != .on
                device.torchMode = on ? .on : .off
                device.unlockForConfiguration()
                DispatchQueue.main.async { self.torchOn = on }
            } catch {
                DispatchQueue.main.async { self.error = "Фонарик недоступен" }
            }
        }
    }
}

extension SSDCameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        if let error {
            DispatchQueue.main.async { self.error = error.localizedDescription }
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            DispatchQueue.main.async { self.error = "Фото не сохранилось" }
            return
        }
        DispatchQueue.main.async {
            self.captured += 1
            self.onPhoto?(data)
        }
    }
}

extension SSDCameraController: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput,
                    didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection],
                    error: Error?) {
        let finished: Bool
        if let error {
            let ns = error as NSError
            finished = (ns.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
            if !finished {
                DispatchQueue.main.async {
                    self.recording = false
                    self.stopTimer()
                    self.error = error.localizedDescription
                    try? FileManager.default.removeItem(at: outputFileURL)
                }
                return
            }
        }
        DispatchQueue.main.async {
            self.recording = false
            self.stopTimer()
            self.captured += 1
            self.onVideo?(outputFileURL)
        }
    }
}

// MARK: - Экран съёмки

struct SSDCameraView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @ObservedObject private var uploads = UploadQueue.shared

    let directory: String
    @StateObject private var camera = SSDCameraController()
    @State private var mode: SSDCaptureMode
    @State private var toast: String?
    @State private var showError = false

    init(directory: String, initialMode: SSDCaptureMode) {
        self.directory = directory
        _mode = State(initialValue: initialMode)
    }

    private var accent: Color { theme.accent ?? Color(red: 0.90, green: 0.30, blue: 0.45) }
    private var where_: String {
        directory.isEmpty ? "SSD" : (directory.split(separator: "/").last.map(String.init) ?? directory)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if camera.ready {
                CameraPreview(session: camera.session)
                    .ignoresSafeArea()
            } else if camera.denied {
                deniedView
            } else {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.3)
            }

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if let toast {
                    Text(toast)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 10)
                        .transition(.opacity)
                }
                controls
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 18)
        }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
        .onAppear {
            camera.onPhoto = { data in save(photo: data) }
            camera.onVideo = { url in save(video: url) }
            camera.start()
        }
        .onDisappear { camera.stop() }
        .onChange(of: camera.error) { _, value in
            if let value {
                toast = value
                showError = true
                camera.error = nil
                Task {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if toast == value { withAnimation(.easeOut(duration: 0.2)) { toast = nil } }
                }
            }
        }
        .alert("Камера", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(toast ?? "Ошибка камеры")
        }
    }

    // MARK: Верхняя панель

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.tap()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text("Съёмка на \(where_)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Text(camera.is4K ? "4K · H.264" : "1080p · H.264")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }

            Spacer(minLength: 0)

            if uploads.busy {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.circle")
                        .font(.system(size: 10, weight: .bold))
                    Text("\(uploads.items.count)")
                        .font(.system(size: 10.5, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
            }

            if camera.hasTorch {
                Button {
                    Haptics.tap()
                    camera.toggleTorch()
                } label: {
                    Image(systemName: camera.torchOn ? "bolt.fill" : "bolt.slash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(camera.torchOn ? .yellow : .white)
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Нижняя панель

    private var controls: some View {
        VStack(spacing: 14) {
            // Переключатель режима
            HStack(spacing: 4) {
                ForEach(SSDCaptureMode.allCases) { value in
                    Button {
                        guard !camera.recording else { return }
                        Haptics.select()
                        withAnimation(.easeInOut(duration: 0.15)) { mode = value }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: value.icon)
                                .font(.system(size: 9, weight: .bold))
                            Text(value.title)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .foregroundStyle(mode == value ? .black : .white)
                        .background(mode == value ? Color.white : Color.white.opacity(0.18),
                                    in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if camera.recording {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 8, height: 8)
                    Text(clock(camera.seconds))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
            }

            Button {
                Haptics.select()
                if mode == .photo {
                    camera.capturePhoto()
                } else {
                    camera.toggleRecording()
                }
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 4)
                        .frame(width: 74, height: 74)
                    if mode == .photo {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 60, height: 60)
                    } else {
                        RoundedRectangle(cornerRadius: camera.recording ? 6 : 30, style: .continuous)
                            .fill(Color.red)
                            .frame(width: camera.recording ? 30 : 60,
                                   height: camera.recording ? 30 : 60)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(!camera.ready)
            .opacity(camera.ready ? 1 : 0.4)

            Text(mode == .photo
                 ? "Фото уйдёт в очередь и на SSD, в галерею iPhone не попадёт"
                 : "Видео \(camera.is4K ? "4K" : "1080p") · до 20 минут · запись идёт пока экран открыт")
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var deniedView: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.metering.unknown")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.white.opacity(0.8))
            Text("Нет доступа к камере")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            Text("Разрешите камеру в настройках iPhone — без этого снять фото и видео нельзя.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
            Button("Открыть Настройки") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color.white, in: Capsule())
            .foregroundStyle(.black)
            Button("Закрыть") { dismiss() }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    // MARK: Сохранение

    private func save(photo data: Data) {
        let isJPEG = data.count > 2 && data[0] == 0xFF && data[1] == 0xD8
        let name = "IMG_\(stamp()).\(isJPEG ? "jpg" : "heic")"
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: tmp, options: .atomic)
            _ = try UploadQueue.shared.enqueue(copyOf: tmp, name: name,
                                               directory: directory, kind: "photo")
            Haptics.success()
            flashToast("Фото в очереди — отправляю на SSD")
            UploadQueue.shared.resume(tools: tools)
        } catch {
            toast = "Не сохранилось: \(error.localizedDescription)"
            showError = true
        }
    }

    private func save(video url: URL) {
        let name = "VID_\(stamp()).mov"
        do {
            _ = try UploadQueue.shared.enqueue(copyOf: url, name: name,
                                               directory: directory, kind: "video")
            Haptics.success()
            flashToast("Видео в очереди — отправляю на SSD")
            UploadQueue.shared.resume(tools: tools)
        } catch {
            toast = "Не сохранилось: \(error.localizedDescription)"
            showError = true
        }
    }

    private func flashToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toast == text { withAnimation(.easeOut(duration: 0.2)) { toast = nil } }
        }
    }

    private func stamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter.string(from: Date())
    }

    private func clock(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
