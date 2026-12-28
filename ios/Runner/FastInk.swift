import Foundation
import Metal
import QuartzCore
import simd
import UIKit

/// Low-latency Metal wet-stroke overlay for iOS / iPadOS (`lib/ink/fast_ink.dart`), matching `FastInk.kt`'s
/// channel contract and capsule-SDF pen formula.
///
/// How it sees the Apple Pencil without taking it: `NotationWindow.sendEvent(_:)` calls `watch(_:in:)` before
/// `super.sendEvent(_:)`, so Flutter receives every touch unchanged. The overlay view itself is non-interactive,
/// returns `nil` from `hitTest`, is hidden from accessibility, and stays `isHidden = true` whenever idle.
final class FastInkOverlay: NSObject {
  private struct Style {
    let color: UInt32
    let width: Float
    let sensitivity: Float
    let curve: Float
    let tilt: Float
  }

  private struct InkPoint {
    let x: Float
    let y: Float
    let pressure: Float
    let lean: Float
  }

  private struct InkVertex {
    var pos: SIMD2<Float>
    var a: SIMD2<Float>
    var b: SIMD2<Float>
    var r: SIMD2<Float>
  }

  private struct InkUniforms {
    var viewport: SIMD2<Float>
    var padding: SIMD2<Float> = .zero
    var color: SIMD4<Float>
  }

  private static let shaderSource = """
  #include <metal_stdlib>
  using namespace metal;

  struct InkVertex {
    float2 pos;
    float2 a;
    float2 b;
    float2 r;
  };

  struct InkUniforms {
    float2 viewport;
    float2 _padding;
    float4 color;
  };

  struct VertexOut {
    float4 position [[position]];
    float2 pos;
    float2 a;
    float2 b;
    float2 r;
  };

  vertex VertexOut inkVertex(
    const device InkVertex* vertices [[buffer(0)]],
    constant InkUniforms& uniforms [[buffer(1)]],
    uint vid [[vertex_id]]
  ) {
    InkVertex v = vertices[vid];
    float2 safeSize = max(uniforms.viewport, float2(1.0, 1.0));
    float2 ndc = float2(
      (v.pos.x / safeSize.x) * 2.0 - 1.0,
      1.0 - (v.pos.y / safeSize.y) * 2.0
    );
    VertexOut out;
    out.position = float4(ndc, 0.0, 1.0);
    out.pos = v.pos;
    out.a = v.a;
    out.b = v.b;
    out.r = v.r;
    return out;
  }

  fragment float4 inkFragment(
    VertexOut in [[stage_in]],
    constant InkUniforms& uniforms [[buffer(1)]]
  ) {
    float2 d = in.b - in.a;
    float dd = dot(d, d);
    float t = dd < 0.0001 ? 0.0 : clamp(dot(in.pos - in.a, d) / dd, 0.0, 1.0);
    float r = mix(in.r.x, in.r.y, t);
    float cover = clamp(r + 0.5 - length(in.pos - (in.a + d * t)), 0.0, 1.0);
    return uniforms.color * cover;
  }
  """

  private weak var hostWindow: UIWindow?
  private var metalView: FastInkMetalView?
  private var device: MTLDevice?
  private var commandQueue: MTLCommandQueue?
  private var pipelineState: MTLRenderPipelineState?
  private var vertexBuffers: [MTLBuffer?] = [nil, nil, nil]
  private var vertexBufferIndex = 0
  private let frameSemaphore = DispatchSemaphore(value: 3)
  private var clipRect: CGRect?
  private var vertices: [InkVertex] = []
  private var failed = false
  private var suspended = false

  // Active Apple Pencil stroke state (main thread only).
  private var activeTouchID: ObjectIdentifier?
  private var generation = 0
  private var beganGeneration = -1
  private var committedPoints: [InkPoint] = []
  private var predictedPoints: [InkPoint] = []
  private var style: Style?
  private var penUp = false
  private var showing = false

  override init() {
    super.init()
    let center = NotificationCenter.default
    center.addObserver(
      self,
      selector: #selector(handleWillResignActive),
      name: UIApplication.willResignActiveNotification,
      object: nil
    )
    center.addObserver(
      self,
      selector: #selector(handleDidEnterBackground),
      name: UIApplication.didEnterBackgroundNotification,
      object: nil
    )
    center.addObserver(
      self,
      selector: #selector(handleDidBecomeActive),
      name: UIApplication.didBecomeActiveNotification,
      object: nil
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  /// Installs the pass-through Metal overlay on [window]. Safe to call repeatedly.
  func attach(to window: UIWindow) {
    if hostWindow === window && metalView != nil {
      return
    }
    metalView?.removeFromSuperview()
    hostWindow = window

    let view = FastInkMetalView(frame: window.bounds)
    view.onBoundsChanged = { [weak self] in
      self?.handleResize()
    }
    window.addSubview(view)
    metalView = view
  }

  /// Whether Metal is ready on this device; lazily compiles the pipeline so the first stroke isn't stalled.
  func available() -> Bool {
    if failed { return false }
    if pipelineState != nil { return true }
    guard let view = metalView else { return false }
    guard let mtlDevice = MTLCreateSystemDefaultDevice(),
          let queue = mtlDevice.makeCommandQueue() else {
      failed = true
      return false
    }
    do {
      let library = try mtlDevice.makeLibrary(source: Self.shaderSource, options: nil)
      guard let vertexFunction = library.makeFunction(name: "inkVertex"),
            let fragmentFunction = library.makeFunction(name: "inkFragment") else {
        failed = true
        return false
      }
      let descriptor = MTLRenderPipelineDescriptor()
      descriptor.vertexFunction = vertexFunction
      descriptor.fragmentFunction = fragmentFunction
      let attachment = descriptor.colorAttachments[0]!
      attachment.pixelFormat = .bgra8Unorm
      attachment.isBlendingEnabled = true
      attachment.rgbBlendOperation = .add
      attachment.alphaBlendOperation = .add
      attachment.sourceRGBBlendFactor = .one
      attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
      attachment.sourceAlphaBlendFactor = .one
      attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha

      let pipeline = try mtlDevice.makeRenderPipelineState(descriptor: descriptor)
      view.metalLayer.device = mtlDevice
      device = mtlDevice
      commandQueue = queue
      pipelineState = pipeline
      return true
    } catch {
      failed = true
      return false
    }
  }

  /// Flutter begins a plain pen stroke: sets its visual style and renders what was captured since `.began`.
  /// Optional [clipRect] is in drawable pixels (top-left origin).
  func begin(
    color: UInt32,
    width: Double,
    scale: Double,
    pixelRatio: Double,
    sensitivity: Double,
    curve: Double,
    tilt: Double,
    clipRect: CGRect? = nil
  ) -> Bool {
    guard !suspended, available(), activeTouchID != nil else { return false }
    if let view = metalView, let superview = view.superview, superview.subviews.last !== view {
      superview.bringSubviewToFront(view)
    }
    style = Style(
      color: color,
      width: Float(width * scale * pixelRatio),
      sensitivity: Float(sensitivity),
      curve: Float(curve),
      tilt: Float(tilt)
    )
    self.clipRect = clipRect
    beganGeneration = generation
    showing = true
    render(final: penUp)
    return true
  }

  /// Flutter has painted the finished stroke: clears and hides the overlay after a brief frame delay so there is no flash.
  func end() {
    let gen = generation
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.024) { [weak self] in
      guard let self = self else { return }
      if gen == self.generation && self.beganGeneration == self.generation {
        self.clearNow()
      }
    }
  }

  /// Clears and hides the overlay immediately (stroke dropped or cancelled).
  func cancel() {
    clearNow()
  }

  /// Observes raw window touch events before Flutter. Never consumes or alters [event].
  func watch(_ event: UIEvent, in window: UIWindow) {
    guard !suspended, !failed, pipelineState != nil, let view = metalView, let touches = event.allTouches else {
      return
    }
    for touch in touches where touch.type == .pencil {
      switch touch.phase {
      case .began:
        if showing {
          clearNow()
        }
        generation += 1
        activeTouchID = ObjectIdentifier(touch)
        penUp = false
        committedPoints.removeAll(keepingCapacity: true)
        predictedPoints.removeAll(keepingCapacity: true)
        appendCoalesced(touch, event: event, in: view)
      case .moved:
        guard activeTouchID == ObjectIdentifier(touch) else { continue }
        appendCoalesced(touch, event: event, in: view)
        predictedPoints.removeAll(keepingCapacity: true)
        if let predicted = event.predictedTouches(for: touch), !predicted.isEmpty {
          for sample in predicted {
            addPoint(sample, in: view, into: &predictedPoints)
          }
        }
        if style != nil {
          render(final: false)
        }
      case .ended:
        guard activeTouchID == ObjectIdentifier(touch) else { continue }
        appendCoalesced(touch, event: event, in: view)
        predictedPoints.removeAll(keepingCapacity: true)
        activeTouchID = nil
        penUp = true
        if style != nil {
          render(final: true)
        }
      case .cancelled:
        guard activeTouchID == ObjectIdentifier(touch) else { continue }
        predictedPoints.removeAll(keepingCapacity: true)
        activeTouchID = nil
        penUp = true
        if showing || !committedPoints.isEmpty {
          clearNow()
        }
      default:
        continue
      }
    }
  }

  // MARK: - Lifecycle

  @objc private func handleWillResignActive() {
    suspended = true
    activeTouchID = nil
    penUp = true
    clearNow()
  }

  @objc private func handleDidEnterBackground() {
    suspended = true
    activeTouchID = nil
    penUp = true
    clearNow()
  }

  @objc private func handleDidBecomeActive() {
    suspended = false
  }

  private func handleResize() {
    activeTouchID = nil
    penUp = true
    if showing || !committedPoints.isEmpty {
      clearNow()
    }
  }

  // MARK: - Touch sampling

  private func appendCoalesced(_ touch: UITouch, event: UIEvent, in view: UIView) {
    if let coalesced = event.coalescedTouches(for: touch), !coalesced.isEmpty {
      for sample in coalesced {
        addPoint(sample, in: view, into: &committedPoints)
      }
    } else {
      addPoint(touch, in: view, into: &committedPoints)
    }
  }

  private func addPoint(_ touch: UITouch, in view: UIView, into target: inout [InkPoint]) {
    let scale = Float(metalView?.metalLayer.contentsScale ?? view.contentScaleFactor)
    let location = touch.preciseLocation(in: view)
    let rawPressure: Float
    if touch.maximumPossibleForce > 0 {
      rawPressure = min(1, max(0, Float(touch.force / touch.maximumPossibleForce)))
    } else {
      rawPressure = 0.5
    }
    // iOS altitudeAngle is pi/2 when upright and 0 when flat; Notation lean is 0 upright and 1 flat.
    let lean = min(1, max(0, Float(1.0 - touch.altitudeAngle / (.pi / 2.0))))
    target.append(InkPoint(
      x: Float(location.x) * scale,
      y: Float(location.y) * scale,
      pressure: rawPressure,
      lean: lean
    ))
  }

  // MARK: - Metal rendering

  private func clearNow() {
    showing = false
    style = nil
    clipRect = nil
    beganGeneration = -1
    committedPoints.removeAll(keepingCapacity: true)
    predictedPoints.removeAll(keepingCapacity: true)
    guard let view = metalView else { return }
    view.isHidden = true
    // Never submit Metal command buffers while inactive or backgrounded.
    guard !suspended, !failed, pipelineState != nil, let queue = commandQueue else { return }
    guard let drawable = view.metalLayer.nextDrawable(),
          let commandBuffer = queue.makeCommandBuffer() else { return }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = drawable.texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
    guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
    encoder.endEncoding()
    commandBuffer.present(drawable)
    commandBuffer.commit()
  }

  private func render(final: Bool) {
    guard !suspended,
          !failed,
          let view = metalView,
          let mtlDevice = device,
          let queue = commandQueue,
          let pipeline = pipelineState,
          let style = style else { return }

    let committedCount = committedPoints.count
    let predictedCount = final ? 0 : predictedPoints.count
    let total = committedCount + predictedCount
    guard total > 0 else { return }

    // Drop excess 240 Hz intermediate frames instead of blocking sendEvent or racing active vertexBuffers.
    let waitResult = final
      ? frameSemaphore.wait(timeout: .now() + .milliseconds(16))
      : frameSemaphore.wait(timeout: .now())
    guard waitResult == .success else { return }

    var handedToGPU = false
    defer {
      if !handedToGPU {
        frameSemaphore.signal()
      }
    }

    // Match FastInk.kt / StylusSettings.response / pressureFactor width calculation.
    let exponent = pow(2.0, Double(min(1, max(-1, style.curve))) * 1.5)
    var radii: [Float] = []
    radii.reserveCapacity(total)
    var smooth: Float = 0
    for index in 0..<total {
      let pt = index < committedCount ? committedPoints[index] : predictedPoints[index - committedCount]
      let clampedP = Double(min(1, max(0, pt.pressure)))
      let shaped = Float(pow(clampedP, exponent))
      let combined = min(1, max(0, shaped + style.tilt * pt.lean))
      smooth = (index == 0) ? combined : (smooth * 0.6 + combined * 0.4)
      let factor = 1.0 - style.sensitivity + style.sensitivity * (0.35 + 1.3 * smooth)
      radii.append(max(0.5, style.width * factor / 2.0))
    }

    let segments = max(1, total - 1)
    vertices.removeAll(keepingCapacity: true)
    vertices.reserveCapacity(segments * 6)

    for i in 0..<segments {
      let j = min(i + 1, total - 1)
      let p0 = i < committedCount ? committedPoints[i] : predictedPoints[i - committedCount]
      let p1 = j < committedCount ? committedPoints[j] : predictedPoints[j - committedCount]
      let a = SIMD2<Float>(p0.x, p0.y)
      let b = SIMD2<Float>(p1.x, p1.y)
      let r = SIMD2<Float>(radii[i], radii[j])
      let grow = max(radii[i], radii[j]) + 2.0
      let minX = min(p0.x, p1.x) - grow
      let maxX = max(p0.x, p1.x) + grow
      let minY = min(p0.y, p1.y) - grow
      let maxY = max(p0.y, p1.y) + grow

      vertices.append(InkVertex(pos: SIMD2<Float>(minX, minY), a: a, b: b, r: r))
      vertices.append(InkVertex(pos: SIMD2<Float>(maxX, minY), a: a, b: b, r: r))
      vertices.append(InkVertex(pos: SIMD2<Float>(maxX, maxY), a: a, b: b, r: r))
      vertices.append(InkVertex(pos: SIMD2<Float>(minX, minY), a: a, b: b, r: r))
      vertices.append(InkVertex(pos: SIMD2<Float>(maxX, maxY), a: a, b: b, r: r))
      vertices.append(InkVertex(pos: SIMD2<Float>(minX, maxY), a: a, b: b, r: r))
    }

    let byteLength = vertices.count * MemoryLayout<InkVertex>.stride
    let slot = vertexBufferIndex
    vertexBufferIndex = (vertexBufferIndex + 1) % vertexBuffers.count
    var buffer = vertexBuffers[slot]
    if buffer == nil || buffer!.length < byteLength {
      let allocatedLength = max(byteLength * 2, 16 * 1024)
      buffer = mtlDevice.makeBuffer(length: allocatedLength, options: .storageModeShared)
      vertexBuffers[slot] = buffer
    }
    guard let vertexBuffer = buffer else { return }
    vertices.withUnsafeBytes { raw in
      if let base = raw.baseAddress {
        vertexBuffer.contents().copyMemory(from: base, byteCount: byteLength)
      }
    }

    let drawableSize = view.metalLayer.drawableSize
    let argb = style.color
    let alpha = Float((argb >> 24) & 0xFF) / 255.0
    let red = Float((argb >> 16) & 0xFF) / 255.0 * alpha
    let green = Float((argb >> 8) & 0xFF) / 255.0 * alpha
    let blue = Float(argb & 0xFF) / 255.0 * alpha
    var uniforms = InkUniforms(
      viewport: SIMD2<Float>(Float(drawableSize.width), Float(drawableSize.height)),
      color: SIMD4<Float>(red, green, blue, alpha)
    )

    guard let drawable = view.metalLayer.nextDrawable(),
          let commandBuffer = queue.makeCommandBuffer() else { return }

    var scissor: MTLScissorRect?
    if let rect = clipRect,
       rect.origin.x.isFinite, rect.origin.y.isFinite,
       rect.size.width.isFinite, rect.size.height.isFinite {
      let texW = drawable.texture.width
      let texH = drawable.texture.height
      let minX = max(0, min(texW, Int(floor(rect.minX))))
      let minY = max(0, min(texH, Int(floor(rect.minY))))
      let maxX = max(0, min(texW, Int(ceil(rect.maxX))))
      let maxY = max(0, min(texH, Int(ceil(rect.maxY))))
      let w = maxX - minX
      let h = maxY - minY
      guard w > 0, h > 0 else { return }
      scissor = MTLScissorRect(x: minX, y: minY, width: w, height: h)
    }

    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = drawable.texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)

    guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
    encoder.setRenderPipelineState(pipeline)
    if let scissor = scissor {
      encoder.setScissorRect(scissor)
    }
    encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
    encoder.setVertexBytes(&uniforms, length: MemoryLayout<InkUniforms>.stride, index: 1)
    encoder.setFragmentBytes(&uniforms, length: MemoryLayout<InkUniforms>.stride, index: 1)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    encoder.endEncoding()

    handedToGPU = true
    commandBuffer.addCompletedHandler { [weak self] _ in
      self?.frameSemaphore.signal()
    }
    view.isHidden = false
    commandBuffer.present(drawable)
    commandBuffer.commit()
  }
}

private final class FastInkMetalView: UIView {
  override class var layerClass: AnyClass {
    return CAMetalLayer.self
  }

  var metalLayer: CAMetalLayer {
    return layer as! CAMetalLayer
  }

  var onBoundsChanged: (() -> Void)?
  private var lastDrawableSize: CGSize = .zero

  override init(frame: CGRect) {
    super.init(frame: frame)
    configureLayer()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    configureLayer()
  }

  private func configureLayer() {
    isUserInteractionEnabled = false
    isOpaque = false
    backgroundColor = .clear
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    isHidden = true
    autoresizingMask = [.flexibleWidth, .flexibleHeight]

    metalLayer.pixelFormat = .bgra8Unorm
    metalLayer.isOpaque = false
    metalLayer.framebufferOnly = true
    metalLayer.presentsWithTransaction = false
    metalLayer.backgroundColor = UIColor.clear.cgColor
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    return nil
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    updateDrawableSize()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    updateDrawableSize()
  }

  private func updateDrawableSize() {
    let scale = window?.screen.scale ?? UIScreen.main.scale
    if metalLayer.contentsScale != scale {
      metalLayer.contentsScale = scale
    }
    let newSize = CGSize(
      width: max(1, (bounds.width * scale).rounded()),
      height: max(1, (bounds.height * scale).rounded())
    )
    if newSize != lastDrawableSize {
      let hadSize = lastDrawableSize != .zero
      lastDrawableSize = newSize
      metalLayer.drawableSize = newSize
      if hadSize {
        onBoundsChanged?()
      }
    }
  }
}
