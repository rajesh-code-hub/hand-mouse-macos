//
//  CameraPipeline.swift
//  HandMouse
//

import AVFoundation
import Vision

/// One processed camera frame.
nonisolated struct HandSample: Sendable {
    /// Index fingertip: drives the cursor. Normalized 0...1, origin top-left, already mirrored.
    var pointer: CGPoint
    /// How sure Vision is about the index fingertip (0...1).
    var indexConfidence: Float
    /// Index fingertip to thumb tip distance, divided by hand size.
    /// Small means the fingers are pinched together. nil if it can't be measured.
    var pinchRatio: CGFloat?
    /// Capture time of the frame (seconds, host clock). Used for smoothing so timing is exact.
    var time: Double
    /// Width ÷ height of the camera image.
    var aspect: CGFloat
}

/// Owns the camera session and runs Vision hand-pose detection on a background queue.
nonisolated final class CameraPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    var onSample: (@Sendable (HandSample?) -> Void)?

    private let queue = DispatchQueue(label: "HandMouse.camera")
    private let request: VNDetectHumanHandPoseRequest

    override init() {
        request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
        super.init()
    }

    /// Returns an error message, or nil on success.
    func configureAndStart() -> String? {
        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return "No camera found"
        }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            return "Could not read camera frames"
        }
        session.addOutput(output)
        session.commitConfiguration()

        lockFrameRate(device)

        queue.async { self.session.startRunning() }
        return nil
    }

    /// Ask for a steady 30–60 fps so the camera doesn't drop to ~15 fps in dim light,
    /// which makes the pointer move in steps.
    private func lockFrameRate(_ device: AVCaptureDevice) {
        // Use one supported range so both values are always valid for this camera.
        guard let range = device.activeFormat.videoSupportedFrameRateRanges.max(by: { $0.maxFrameRate < $1.maxFrameRate }),
              range.maxFrameRate >= 30 else { return }
        let target = min(range.maxFrameRate, 60)
        let minimum = max(range.minFrameRate, min(30.0, target))
        do {
            try device.lockForConfiguration()
            device.activeVideoMinFrameDuration = CMTime(value: 1000, timescale: Int32(target * 1000))
            device.activeVideoMaxFrameDuration = CMTime(value: 1000, timescale: Int32(minimum * 1000))
            device.unlockForConfiguration()
        } catch {
            // Keep the camera's own frame rate if it can't be changed.
        }
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let handler = VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: .up)
        // Normalized x and y have different pixel scales (16:9), so correct distances by the aspect ratio.
        var aspect: CGFloat = 16.0 / 9.0
        if let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
            if h > 0 { aspect = CGFloat(w) / CGFloat(h) }
        }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot((a.x - b.x) * aspect, a.y - b.y)
        }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        do {
            try handler.perform([request])
            guard let hand = request.results?.first else { onSample?(nil); return }

            let index = try hand.recognizedPoint(.indexTip)
            let thumb = try hand.recognizedPoint(.thumbTip)
            let wrist = try hand.recognizedPoint(.wrist)
            let middleKnuckle = try hand.recognizedPoint(.middleMCP)

            // A hidden fingertip, for example in a fist, is not a missing hand.
            let isPalmVisible = wrist.confidence > 0.5 && middleKnuckle.confidence > 0.5
            guard index.confidence > 0.3 || isPalmVisible || thumb.confidence > 0.5 else {
                onSample?(nil)
                return
            }

            // Vision's origin is bottom-left. Flip to top-left and mirror horizontally,
            // so moving your hand right moves the cursor right.
            let pointer = CGPoint(x: 1 - index.location.x, y: 1 - index.location.y)

            // Only measure a pinch when Vision is confident about both fingertips.
            // Guessed fingertips are the main cause of false clicks.
            var pinchRatio: CGFloat?
            if index.confidence > 0.3, thumb.confidence > 0.3,
               let size = handSize(of: hand, distance: distance), size > 0.02 {
                pinchRatio = distance(index.location, thumb.location) / size
            }

            onSample?(HandSample(pointer: pointer, indexConfidence: index.confidence,
                                 pinchRatio: pinchRatio, time: time, aspect: aspect))
        } catch {
            onSample?(nil)
        }
    }

    /// Hand size in the image, so a pinch means the same thing near and far from the camera.
    /// Turning the hand makes some lengths look shorter, so measure several and use the largest.
    private func handSize(of hand: VNHumanHandPoseObservation,
                          distance: (CGPoint, CGPoint) -> CGFloat) -> CGFloat? {
        func location(_ joint: VNHumanHandPoseObservation.JointName) -> CGPoint? {
            guard let point = try? hand.recognizedPoint(joint), point.confidence > 0.3 else { return nil }
            return point.location
        }

        var sizes: [CGFloat] = []
        if let wrist = location(.wrist) {
            let joints: [VNHumanHandPoseObservation.JointName] = [.indexMCP, .middleMCP, .ringMCP, .littleMCP]
            let knuckles = joints.compactMap { location($0) }
            sizes = knuckles.map { distance(wrist, $0) }
        }
        if let index = location(.indexMCP), let little = location(.littleMCP) {
            sizes.append(distance(index, little) / 0.8)   // knuckle width is about 0.8 of the palm length
        }
        return sizes.max()
    }
}
