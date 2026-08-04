#if canImport(UIKit)
  import ImageIO
  import QuartzCore
  import UIKit

  private enum NexiAnimationChannel {
    case ambient
    case action
  }

  @MainActor
  private final class NexiAtlasStore {
    static let shared = NexiAtlasStore()

    private var images: [NexiAtlasID: CGImage] = [:]
    private var unavailableAtlases: Set<NexiAtlasID> = []

    private init() {}

    func image(for atlas: NexiAtlasID) -> CGImage? {
      if let image = images[atlas] {
        return image
      }
      guard !unavailableAtlases.contains(atlas) else { return nil }
      let name = NexiAtlasResourceCatalog.resourceName(for: atlas)
      guard let image = Self.load(named: name) else {
        unavailableAtlases.insert(atlas)
        return nil
      }
      images[atlas] = image
      return image
    }

    private static func load(named name: String) -> CGImage? {
      guard
        let url = Bundle.module.url(
          forResource: name,
          withExtension: "png"
        )
      else {
        return nil
      }
      let options =
        [
          kCGImageSourceShouldCache: true,
          kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
      guard
        let source = CGImageSourceCreateWithURL(
          url as CFURL,
          options
        )
      else {
        return nil
      }
      return CGImageSourceCreateImageAtIndex(source, 0, options)
    }
  }

  @MainActor
  private final class NexiLayerChannel {
    let bind = CALayer()
    let ambient = CALayer()
    let action = CALayer()
    let attention = CALayer()
    let content = CALayer()
    let baseOpacity: Float

    init(
      definition: NexiRigNodeDefinition,
      atlasStore: NexiAtlasStore
    ) {
      baseOpacity = definition.baseOpacity
      configure(
        bind,
        bounds: CGRect(origin: .zero, size: definition.frame.size),
        pivot: definition.pivot,
        position: CGPoint(
          x: definition.frame.minX
            + definition.frame.width * definition.pivot.x,
          y: definition.frame.minY
            + definition.frame.height * definition.pivot.y
        )
      )
      for layer in [ambient, action, attention, content] {
        configure(
          layer,
          bounds: bind.bounds,
          pivot: definition.pivot,
          position: CGPoint(
            x: bind.bounds.width * definition.pivot.x,
            y: bind.bounds.height * definition.pivot.y
          )
        )
      }

      bind.addSublayer(ambient)
      ambient.addSublayer(action)
      action.addSublayer(attention)
      attention.addSublayer(content)
      content.opacity = baseOpacity
      bind.zPosition = CGFloat(definition.zIndex)

      if let atlas = definition.atlas,
        let rect = definition.contentsRect,
        let image = atlasStore.image(for: atlas)
      {
        let artwork = CALayer()
        artwork.frame = content.bounds
        artwork.contents = image
        artwork.contentsRect = rect.cgRect
        artwork.contentsGravity = .resizeAspect
        artwork.contentsScale = UIScreen.main.scale
        artwork.minificationFilter = .trilinear
        artwork.magnificationFilter = .linear
        artwork.allowsEdgeAntialiasing = true
        content.addSublayer(artwork)
      }
    }

    func layer(for channel: NexiAnimationChannel) -> CALayer {
      switch channel {
      case .ambient:
        ambient
      case .action:
        action
      }
    }

    private func configure(
      _ layer: CALayer,
      bounds: CGRect,
      pivot: CGPoint,
      position: CGPoint
    ) {
      layer.bounds = bounds
      layer.anchorPoint = pivot
      layer.position = position
      layer.actions = [
        "position": NSNull(),
        "bounds": NSNull(),
        "transform": NSNull(),
        "opacity": NSNull(),
      ]
    }
  }

  @MainActor
  private final class NexiRig {
    let host = CALayer()
    private let shadow = CAGradientLayer()
    private let shadowMask = CAShapeLayer()
    private let sparkleEmitter = CAEmitterLayer()
    private var channels: [NexiNodeID: NexiLayerChannel] = [:]
    private var propArtwork: CALayer?
    private var emitterStopTask: Task<Void, Never>?
    private(set) var isPaused = false

    init(definition: NexiRigDefinition) {
      host.bounds = CGRect(origin: .zero, size: NexiRigDefinition.canvasSize)
      host.actions = [
        "position": NSNull(),
        "bounds": NSNull(),
        "transform": NSNull(),
      ]
      buildShadow()
      buildNodes(definition.nodes)
      buildEmitter()
    }

    deinit {
      emitterStopTask?.cancel()
    }

    func layout(in bounds: CGRect) {
      let canvas = NexiRigDefinition.canvasSize
      let scale = min(
        bounds.width / canvas.width,
        bounds.height / canvas.height
      )
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      host.bounds = CGRect(origin: .zero, size: canvas)
      host.position = CGPoint(x: bounds.midX, y: bounds.midY)
      host.transform = CATransform3DMakeScale(scale, scale, 1)
      CATransaction.commit()
    }

    func configure(
      expression: NexiExpression,
      prop: NexiPropKind
    ) {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      setBaseOpacity(.eyes, expression == .sleepy ? 0 : 1)
      setBaseOpacity(.leftPupil, 1)
      setBaseOpacity(.rightPupil, 1)
      setBaseOpacity(.leftLid, 0)
      setBaseOpacity(.rightLid, 0)
      setBaseOpacity(.leftLowerLid, 0)
      setBaseOpacity(.rightLowerLid, 0)
      setBaseOpacity(.closedEyes, expression == .sleepy ? 1 : 0)
      for mouth: NexiNodeID in [
        .neutralMouth, .happyMouth, .openMouth, .laughMouth,
        .grinMouth, .surpriseMouth, .poutMouth, .yawnMouth,
      ] {
        setBaseOpacity(mouth, 0)
      }
      switch expression {
      case .happy, .curious:
        setBaseOpacity(.happyMouth, 1)
      case .surprised:
        setBaseOpacity(.surpriseMouth, 1)
      case .sleepy:
        setBaseOpacity(.yawnMouth, 1)
      }
      setBaseOpacity(
        .neutralBrows,
        expression == .sleepy || expression == .curious ? 0 : 1
      )
      setBaseOpacity(
        .curiousBrows,
        expression == .curious ? 1 : 0
      )
      setBaseOpacity(.rightArm, 1)
      setBaseOpacity(.waveArm, 0)
      setBaseOpacity(.prop, 0)
      CATransaction.commit()
      installProp(prop)
    }

    /// Rebinds the story prop before an autonomous V4 performance. The
    /// container remains hidden until its authored opacity track begins.
    func prepareProp(_ prop: NexiPropKind) {
      installProp(prop)
    }

    /// Removes every render-server animation and restores the authored model
    /// values. This is intentionally different from lifecycle pausing: it is
    /// used only when the user asks for a static mascot.
    func resetToBindPose(expression: NexiExpression) {
      setPaused(false)
      emitterStopTask?.cancel()
      sparkleEmitter.birthRate = 0
      clearAnimations(on: .action)
      clearAnimations(on: .ambient)
      for value in channels.values {
        value.attention.removeAllAnimations()
        value.attention.transform = CATransform3DIdentity
        value.content.removeAllAnimations()
      }
      shadow.removeAllAnimations()
      configure(expression: expression, prop: .none)
    }

    func channel(
      _ id: NexiNodeID,
      animationChannel: NexiAnimationChannel
    ) -> CALayer? {
      channels[id]?.layer(for: animationChannel)
    }

    func visibilityLayer(_ id: NexiNodeID) -> CALayer? {
      channels[id]?.content
    }

    func clearAnimations(on channel: NexiAnimationChannel) {
      let opacityPrefix: String
      switch channel {
      case .ambient:
        opacityPrefix = "nexi.ambient."
      case .action:
        opacityPrefix = "nexi.action."
      }
      for value in channels.values {
        value.layer(for: channel).removeAllAnimations()
        value.layer(for: channel).transform = CATransform3DIdentity
        for key in value.content.animationKeys() ?? []
        where key.hasPrefix(opacityPrefix) {
          value.content.removeAnimation(forKey: key)
        }
      }
      if case .action = channel {
        for key in shadow.animationKeys() ?? []
        where key.hasPrefix("nexi.shadow.action") {
          shadow.removeAnimation(forKey: key)
        }
      }
    }

    func animateContactShadow(for clip: NexiClipDefinition) {
      guard
        let rootTrack = clip.transformTracks.first(where: {
          $0.node == .root
        })
      else { return }

      let transform = CAKeyframeAnimation(keyPath: "transform")
      transform.keyTimes = rootTrack.keyframes.map {
        NSNumber(value: $0.time)
      }
      transform.values = rootTrack.keyframes.map { frame in
        let lift = max(0, -frame.value.y)
        let compression = max(0, frame.value.y)
        let scaleX = max(
          0.70,
          1 - lift / 42 + compression / 90
        )
        let scaleY = max(
          0.56,
          1 - lift / 30 + compression / 120
        )
        return NSValue(
          caTransform3D: CATransform3DMakeScale(
            scaleX,
            scaleY,
            1
          )
        )
      }
      transform.timingFunctions = rootTrack.keyframes.dropFirst().map {
        NexiAnimationCompiler.timingFunction($0.timing)
      }
      NexiAnimationCompiler.configure(transform, clip: clip)
      shadow.add(transform, forKey: "nexi.shadow.action.transform")

      let opacity = CAKeyframeAnimation(keyPath: "opacity")
      opacity.keyTimes = transform.keyTimes
      opacity.values = rootTrack.keyframes.map { frame in
        let lift = max(0, -frame.value.y)
        return Float(max(0.56, 1 - lift / 32))
      }
      opacity.timingFunctions = transform.timingFunctions
      NexiAnimationCompiler.configure(opacity, clip: clip)
      shadow.add(opacity, forKey: "nexi.shadow.action.opacity")
    }

    func settleGaze() {
      animateAttention(
        .leftPupil,
        transform: CATransform3DIdentity,
        duration: 0.13
      )
      animateAttention(
        .rightPupil,
        transform: CATransform3DIdentity,
        duration: 0.145,
        delay: 0.008
      )
      animateAttention(
        .head,
        transform: CATransform3DIdentity,
        duration: 0.23,
        delay: 0.025
      )
      animateAttention(
        .leftEar,
        transform: CATransform3DIdentity,
        duration: 0.27,
        delay: 0.055
      )
      animateAttention(
        .rightEar,
        transform: CATransform3DIdentity,
        duration: 0.285,
        delay: 0.07
      )
      animateAttention(
        .tailTip,
        transform: CATransform3DIdentity,
        duration: 0.32,
        delay: 0.085
      )
    }

    func gaze(x: CGFloat, y: CGFloat) {
      let x = max(-1, min(1, x))
      let y = max(-1, min(1, y))
      animateAttention(
        .leftPupil,
        transform: Self.transform(
          .offset(
            x: Double(x * 2.75),
            y: Double(y * 1.55)
          )
        ),
        duration: 0.105
      )
      animateAttention(
        .rightPupil,
        transform: Self.transform(
          .offset(x: Double(x * 2.95), y: Double(y * 1.5))
        ),
        duration: 0.12,
        delay: 0.008
      )
      animateAttention(
        .head,
        transform: Self.transform(
          .offset(
            x: Double(x * 0.9),
            y: Double(y * 0.55),
            rotation: Double(x * 1.65)
          )
        ),
        duration: 0.21,
        delay: 0.035
      )
      animateAttention(
        .leftEar,
        transform: Self.transform(
          .offset(rotation: Double(-x * 2.5))
        ),
        duration: 0.255,
        delay: 0.075
      )
      animateAttention(
        .rightEar,
        transform: Self.transform(
          .offset(rotation: Double(-x * 2.1))
        ),
        duration: 0.275,
        delay: 0.09
      )
      animateAttention(
        .tailTip,
        transform: Self.transform(
          .offset(rotation: Double(x * 1.4))
        ),
        duration: 0.31,
        delay: 0.11
      )
    }

    func blink(double: Bool) {
      guard let opacity = channels[.eyes]?.content.opacity,
        opacity > 0.5
      else { return }
      let duration = double ? 0.34 : 0.17
      let pupilValues: [Float] =
        double
        ? [1, 0, 1, 0, 1]
        : [1, 0, 0, 1]
      let closedValues: [Float] =
        double
        ? [0, 1, 0, 1, 0]
        : [0, 1, 1, 0]
      let times: [NSNumber] =
        double
        ? [0, 0.18, 0.48, 0.68, 1]
        : [0, 0.28, 0.62, 1]
      addOpacityAnimation(
        to: channels[.leftPupil]?.content,
        values: pupilValues,
        times: times,
        duration: duration,
        key: "nexi.blink.leftPupil"
      )
      addOpacityAnimation(
        to: channels[.rightPupil]?.content,
        values: pupilValues,
        times: times,
        duration: duration,
        delay: 0.009,
        key: "nexi.blink.rightPupil"
      )
      addOpacityAnimation(
        to: channels[.closedEyes]?.content,
        values: closedValues,
        times: times,
        duration: duration,
        key: "nexi.blink.closed"
      )
      for (id, delay) in [
        (NexiNodeID.leftLid, 0.0),
        (.leftLowerLid, 0.0),
        (.rightLid, 0.009),
        (.rightLowerLid, 0.009),
      ] {
        addOpacityAnimation(
          to: channels[id]?.content,
          values: closedValues,
          times: times,
          duration: duration,
          delay: delay,
          key: "nexi.blink.\(id.rawValue).opacity"
        )
        addBlinkTransformAnimation(
          to: channels[id]?.content,
          upper: id == .leftLid || id == .rightLid,
          double: double,
          times: times,
          duration: duration,
          delay: delay,
          key: "nexi.blink.\(id.rawValue).transform"
        )
      }
    }

    func fireSparkles(
      intensity: Float,
      suppressFlashing: Bool
    ) {
      guard !isPaused, intensity > 0.001 else { return }
      emitterStopTask?.cancel()
      sparkleEmitter.birthRate =
        suppressFlashing
        ? min(0.32, intensity * 0.24)
        : intensity
      emitterStopTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(140))
        guard !Task.isCancelled else { return }
        self?.sparkleEmitter.birthRate = 0
      }
    }

    func setPaused(_ paused: Bool) {
      guard paused != isPaused else { return }
      isPaused = paused
      if paused {
        let localTime = host.convertTime(CACurrentMediaTime(), from: nil)
        host.speed = 0
        host.timeOffset = localTime
        sparkleEmitter.birthRate = 0
        emitterStopTask?.cancel()
      } else {
        let pausedTime = host.timeOffset
        host.speed = 1
        host.timeOffset = 0
        host.beginTime = 0
        let current = host.convertTime(CACurrentMediaTime(), from: nil)
        host.beginTime = current - pausedTime
      }
    }

    private func buildNodes(_ definitions: [NexiRigNodeDefinition]) {
      let atlasStore = NexiAtlasStore.shared
      for definition in definitions {
        let channel = NexiLayerChannel(
          definition: definition,
          atlasStore: atlasStore
        )
        channels[definition.id] = channel
        if let parent = definition.parent,
          let parentChannel = channels[parent]
        {
          parentChannel.content.addSublayer(channel.bind)
        } else {
          host.addSublayer(channel.bind)
        }
      }
    }

    private func buildShadow() {
      shadow.frame = CGRect(x: 82, y: 239, width: 92, height: 11)
      shadow.colors = [
        UIColor.black.withAlphaComponent(0.19).cgColor,
        UIColor(
          red: 0.30,
          green: 0.22,
          blue: 0.14,
          alpha: 0.08
        ).cgColor,
        UIColor.clear.cgColor,
      ]
      shadow.startPoint = CGPoint(x: 0, y: 0.5)
      shadow.endPoint = CGPoint(x: 1, y: 0.5)
      shadowMask.frame = shadow.bounds
      shadowMask.path = UIBezierPath(ovalIn: shadow.bounds).cgPath
      shadow.mask = shadowMask
      shadow.zPosition = -10
      host.addSublayer(shadow)
    }

    private func buildEmitter() {
      sparkleEmitter.frame = host.bounds
      sparkleEmitter.emitterPosition = CGPoint(x: 128, y: 118)
      sparkleEmitter.emitterSize = CGSize(width: 174, height: 132)
      sparkleEmitter.emitterShape = .circle
      sparkleEmitter.emitterMode = .outline
      sparkleEmitter.renderMode = .additive
      sparkleEmitter.birthRate = 0

      let cyan = CAEmitterCell()
      cyan.contents = Self.sparkImage(
        color: UIColor(red: 0.08, green: 0.80, blue: 0.90, alpha: 1)
      )
      cyan.birthRate = 5
      cyan.lifetime = 0.68
      cyan.lifetimeRange = 0.16
      cyan.velocity = 9
      cyan.velocityRange = 5
      cyan.emissionRange = .pi * 2
      cyan.scale = 0.64
      cyan.scaleRange = 0.24
      cyan.alphaSpeed = -1.35
      cyan.spinRange = 2

      let orange = CAEmitterCell()
      orange.contents = Self.sparkImage(
        color: UIColor(
          red: 1,
          green: 0.61,
          blue: 0.08,
          alpha: 1
        )
      )
      orange.birthRate = 3
      orange.lifetime = 0.60
      orange.velocity = 8
      orange.velocityRange = 4
      orange.emissionRange = .pi * 2
      orange.scale = 0.52
      orange.scaleRange = 0.18
      orange.alphaSpeed = -1.45
      sparkleEmitter.emitterCells = [cyan, orange]
      // Keep accents behind the puppet. They remain visible around the
      // silhouette without ever covering Nexi's eyes or expression.
      sparkleEmitter.zPosition = -4
      host.addSublayer(sparkleEmitter)
    }

    private func installProp(_ kind: NexiPropKind) {
      propArtwork?.removeFromSuperlayer()
      guard kind != .none, let container = channels[.prop]?.content else {
        propArtwork = nil
        return
      }
      let artwork = Self.makeProp(kind)
      container.addSublayer(artwork)
      propArtwork = artwork
    }

    private static func makeProp(_ kind: NexiPropKind) -> CALayer {
      let root = CALayer()
      root.frame = CGRect(origin: .zero, size: NexiRigDefinition.canvasSize)
      root.actions = ["opacity": NSNull(), "transform": NSNull()]

      if let sprite = v4PropSprite(for: kind),
        let atlas = NexiAtlasStore.shared.image(for: .v4PropFX)
      {
        let artwork = CALayer()
        artwork.frame = sprite.frame
        artwork.contents = atlas
        artwork.contentsRect = sprite.contentsRect.cgRect
        artwork.contentsGravity = .resizeAspect
        artwork.contentsScale = UIScreen.main.scale
        artwork.minificationFilter = .trilinear
        artwork.magnificationFilter = .linear
        artwork.allowsEdgeAntialiasing = true
        root.addSublayer(artwork)
        return root
      }

      switch kind {
      case .paperPlane:
        let shape = CAShapeLayer()
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 165, y: 80))
        path.addLine(to: CGPoint(x: 207, y: 65))
        path.addLine(to: CGPoint(x: 190, y: 101))
        path.addLine(to: CGPoint(x: 183, y: 87))
        path.close()
        shape.path = path.cgPath
        shape.fillColor = UIColor.white.withAlphaComponent(0.96).cgColor
        shape.strokeColor = UIColor.systemTeal.cgColor
        shape.lineWidth = 2.2
        shape.lineJoin = .round

        let fold = CAShapeLayer()
        let foldPath = UIBezierPath()
        foldPath.move(to: CGPoint(x: 183, y: 87))
        foldPath.addLine(to: CGPoint(x: 207, y: 65))
        fold.path = foldPath.cgPath
        fold.strokeColor = UIColor.systemBlue.withAlphaComponent(0.8).cgColor
        fold.lineWidth = 1.6
        fold.lineCap = .round
        root.addSublayer(shape)
        root.addSublayer(fold)

      case .phone:
        let phone = CAGradientLayer()
        phone.frame = CGRect(x: 181, y: 114, width: 27, height: 44)
        phone.cornerRadius = 6.5
        phone.colors = [
          UIColor.systemTeal.cgColor,
          UIColor.systemBlue.cgColor,
        ]
        phone.startPoint = CGPoint(x: 0, y: 0)
        phone.endPoint = CGPoint(x: 1, y: 1)
        phone.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
        phone.borderWidth = 1.8
        let screen = CALayer()
        screen.frame = CGRect(x: 4, y: 6, width: 19, height: 28)
        screen.cornerRadius = 4
        screen.backgroundColor =
          UIColor(
            red: 0.035,
            green: 0.12,
            blue: 0.22,
            alpha: 0.92
          ).cgColor
        let indicator = CALayer()
        indicator.frame = CGRect(x: 10, y: 38, width: 7, height: 2)
        indicator.cornerRadius = 1
        indicator.backgroundColor =
          UIColor.white.withAlphaComponent(0.8)
          .cgColor
        phone.addSublayer(screen)
        phone.addSublayer(indicator)
        root.addSublayer(phone)

      case .magnifier:
        let glass = CAShapeLayer()
        let path = UIBezierPath(
          ovalIn: CGRect(x: 164, y: 65, width: 34, height: 34)
        )
        glass.path = path.cgPath
        glass.fillColor = UIColor.systemTeal.withAlphaComponent(0.12).cgColor
        glass.strokeColor = UIColor.systemTeal.cgColor
        glass.lineWidth = 4
        glass.shadowColor = UIColor.systemBlue.cgColor
        glass.shadowOpacity = 0.22
        glass.shadowRadius = 5
        let handle = CAShapeLayer()
        let handlePath = UIBezierPath()
        handlePath.move(to: CGPoint(x: 190, y: 94))
        handlePath.addLine(to: CGPoint(x: 207, y: 112))
        handle.path = handlePath.cgPath
        handle.strokeColor = UIColor.systemBlue.cgColor
        handle.lineWidth = 6
        handle.lineCap = .round
        root.addSublayer(glass)
        root.addSublayer(handle)

      case .sleep:
        let text = CATextLayer()
        text.frame = CGRect(x: 171, y: 57, width: 50, height: 52)
        text.string = "Z  z"
        text.font = UIFont.systemFont(
          ofSize: 27,
          weight: .bold
        )
        text.fontSize = 27
        text.foregroundColor = UIColor.systemTeal.cgColor
        text.contentsScale = UIScreen.main.scale
        root.addSublayer(text)

      case .note:
        let card = CALayer()
        card.frame = CGRect(x: 166, y: 91, width: 42, height: 52)
        card.cornerRadius = 9
        card.backgroundColor =
          UIColor.white.withAlphaComponent(0.96)
          .cgColor
        card.borderColor = UIColor.systemTeal.cgColor
        card.borderWidth = 2
        card.shadowColor = UIColor.systemBlue.cgColor
        card.shadowOpacity = 0.15
        card.shadowRadius = 5
        for index in 0..<3 {
          let line = CALayer()
          line.frame = CGRect(
            x: 9,
            y: 14 + CGFloat(index) * 10,
            width: index == 2 ? 18 : 25,
            height: 3
          )
          line.cornerRadius = 1.5
          line.backgroundColor =
            UIColor.systemTeal
            .withAlphaComponent(0.72).cgColor
          card.addSublayer(line)
        }
        root.addSublayer(card)

      case .chatBubbles:
        let left = bubbleLayer(
          frame: CGRect(x: 156, y: 79, width: 37, height: 30),
          color: UIColor.systemTeal
        )
        let right = bubbleLayer(
          frame: CGRect(x: 184, y: 93, width: 34, height: 28),
          color: UIColor.systemBlue
        )
        root.addSublayer(left)
        root.addSublayer(right)

      case .archiveBox, .map, .telescope, .photoFrame,
        .wateringCan, .chatPlant, .star, .constellation,
        .footprints, .idea, .none:
        break
      }
      return root
    }

    private static func v4PropSprite(
      for kind: NexiPropKind
    ) -> (contentsRect: NexiNormalizedRect, frame: CGRect)? {
      let pixels: (Double, Double, Double, Double)
      let frame: CGRect
      switch kind {
      case .paperPlane:
        pixels = (68, 97, 212, 180)
        frame = CGRect(x: 160, y: 65, width: 50, height: 43)
      case .phone:
        pixels = (413, 76, 132, 223)
        frame = CGRect(x: 178, y: 105, width: 32, height: 54)
      case .magnifier:
        pixels = (681, 82, 175, 217)
        frame = CGRect(x: 164, y: 62, width: 50, height: 62)
      case .note:
        pixels = (985, 105, 183, 173)
        frame = CGRect(x: 164, y: 88, width: 52, height: 49)
      case .archiveBox:
        pixels = (71, 397, 196, 178)
        frame = CGRect(x: 159, y: 92, width: 59, height: 54)
      case .map:
        pixels = (375, 397, 213, 163)
        frame = CGRect(x: 156, y: 79, width: 64, height: 49)
      case .telescope:
        pixels = (679, 370, 172, 213)
        frame = CGRect(x: 160, y: 70, width: 56, height: 69)
      case .photoFrame:
        pixels = (980, 384, 189, 203)
        frame = CGRect(x: 164, y: 77, width: 52, height: 56)
      case .wateringCan:
        pixels = (62, 667, 241, 188)
        frame = CGRect(x: 153, y: 79, width: 68, height: 53)
      case .chatPlant:
        pixels = (400, 675, 164, 168)
        frame = CGRect(x: 163, y: 76, width: 54, height: 55)
      case .chatBubbles:
        pixels = (657, 674, 220, 183)
        frame = CGRect(x: 155, y: 74, width: 64, height: 53)
      case .star:
        pixels = (992, 670, 175, 192)
        frame = CGRect(x: 171, y: 65, width: 43, height: 47)
      case .footprints:
        pixels = (393, 945, 138, 202)
        frame = CGRect(x: 168, y: 66, width: 39, height: 57)
      case .idea:
        pixels = (656, 962, 223, 174)
        frame = CGRect(x: 158, y: 67, width: 63, height: 49)
      case .constellation:
        pixels = (965, 957, 214, 192)
        frame = CGRect(x: 158, y: 64, width: 61, height: 55)
      case .sleep, .none:
        return nil
      }
      return (
        NexiNormalizedRect.pixels(
          x: pixels.0,
          y: pixels.1,
          width: pixels.2,
          height: pixels.3,
          atlasWidth: 1_254,
          atlasHeight: 1_254
        ),
        frame
      )
    }

    private static func bubbleLayer(
      frame: CGRect,
      color: UIColor
    ) -> CALayer {
      let bubble = CALayer()
      bubble.frame = frame
      bubble.cornerRadius = min(frame.width, frame.height) * 0.34
      bubble.backgroundColor = color.withAlphaComponent(0.92).cgColor
      bubble.borderColor = UIColor.white.withAlphaComponent(0.82).cgColor
      bubble.borderWidth = 1.5
      let dotWidth: CGFloat = 3.2
      for index in 0..<3 {
        let dot = CALayer()
        dot.frame = CGRect(
          x: 9 + CGFloat(index) * 7,
          y: frame.height * 0.46,
          width: dotWidth,
          height: dotWidth
        )
        dot.cornerRadius = dotWidth / 2
        dot.backgroundColor =
          UIColor.white.withAlphaComponent(0.9)
          .cgColor
        bubble.addSublayer(dot)
      }
      return bubble
    }

    private static func sparkImage(color: UIColor) -> CGImage? {
      let renderer = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12))
      return renderer.image { context in
        context.cgContext.setFillColor(color.cgColor)
        let sparkle = UIBezierPath()
        sparkle.move(to: CGPoint(x: 6, y: 0))
        sparkle.addCurve(
          to: CGPoint(x: 12, y: 6),
          controlPoint1: CGPoint(x: 6.8, y: 4.7),
          controlPoint2: CGPoint(x: 7.3, y: 5.2)
        )
        sparkle.addCurve(
          to: CGPoint(x: 6, y: 12),
          controlPoint1: CGPoint(x: 7.3, y: 6.8),
          controlPoint2: CGPoint(x: 6.8, y: 7.3)
        )
        sparkle.addCurve(
          to: CGPoint(x: 0, y: 6),
          controlPoint1: CGPoint(x: 5.2, y: 7.3),
          controlPoint2: CGPoint(x: 4.7, y: 6.8)
        )
        sparkle.addCurve(
          to: CGPoint(x: 6, y: 0),
          controlPoint1: CGPoint(x: 4.7, y: 5.2),
          controlPoint2: CGPoint(x: 5.2, y: 4.7)
        )
        sparkle.close()
        sparkle.fill()
      }.cgImage
    }

    private func setBaseOpacity(_ id: NexiNodeID, _ opacity: Float) {
      channels[id]?.content.opacity = opacity
    }

    private func animateAttention(
      _ id: NexiNodeID,
      transform: CATransform3D,
      duration: TimeInterval = 0.14,
      delay: TimeInterval = 0
    ) {
      guard let layer = channels[id]?.attention else { return }
      let from = layer.presentation()?.transform ?? layer.transform
      layer.transform = transform
      let animation = CABasicAnimation(keyPath: "transform")
      animation.fromValue = NSValue(caTransform3D: from)
      animation.toValue = NSValue(caTransform3D: transform)
      animation.duration = duration
      if delay > 0 {
        animation.beginTime =
          layer.convertTime(
            CACurrentMediaTime(),
            from: nil
          ) + delay
        animation.fillMode = .backwards
      }
      animation.timingFunction = CAMediaTimingFunction(
        controlPoints: 0.2,
        0.75,
        0.3,
        1
      )
      layer.add(animation, forKey: "nexi.attention.follow")
    }

    private func addOpacityAnimation(
      to layer: CALayer?,
      values: [Float],
      times: [NSNumber],
      duration: TimeInterval,
      delay: TimeInterval = 0,
      key: String
    ) {
      guard let layer else { return }
      let animation = CAKeyframeAnimation(keyPath: "opacity")
      animation.values = values
      animation.keyTimes = times
      animation.duration = duration
      animation.calculationMode = .linear
      if delay > 0 {
        animation.beginTime =
          layer.convertTime(
            CACurrentMediaTime(),
            from: nil
          ) + delay
        animation.fillMode = .backwards
      }
      layer.add(animation, forKey: key)
    }

    private func addBlinkTransformAnimation(
      to layer: CALayer?,
      upper: Bool,
      double: Bool,
      times: [NSNumber],
      duration: TimeInterval,
      delay: TimeInterval,
      key: String
    ) {
      guard let layer else { return }
      let direction: CGFloat = upper ? -1 : 1
      var open = CATransform3DMakeTranslation(0, direction * 3.2, 0)
      open = CATransform3DScale(open, 1, 0.36, 1)
      let closed = CATransform3DIdentity
      let transforms =
        double
        ? [open, closed, open, closed, open]
        : [open, closed, closed, open]
      let animation = CAKeyframeAnimation(keyPath: "transform")
      animation.values = transforms.map(NSValue.init(caTransform3D:))
      animation.keyTimes = times
      animation.duration = duration
      animation.calculationMode = .linear
      if delay > 0 {
        animation.beginTime =
          layer.convertTime(
            CACurrentMediaTime(),
            from: nil
          ) + delay
        animation.fillMode = .backwards
      }
      layer.add(animation, forKey: key)
    }

    fileprivate static func transform(
      _ value: NexiTransformValue
    ) -> CATransform3D {
      var result = CATransform3DIdentity
      result = CATransform3DTranslate(
        result,
        value.x,
        value.y,
        0
      )
      result = CATransform3DRotate(
        result,
        value.rotationDegrees * .pi / 180,
        0,
        0,
        1
      )
      return CATransform3DScale(
        result,
        value.scaleX,
        value.scaleY,
        1
      )
    }
  }

  @MainActor
  private enum NexiAnimationCompiler {
    static func apply(
      _ clip: NexiClipDefinition,
      to rig: NexiRig,
      channel: NexiAnimationChannel,
      blendFromPresentation: Bool
    ) {
      let presentedTransforms: [NexiNodeID: CATransform3D] = Dictionary(
        uniqueKeysWithValues: clip.transformTracks.compactMap { track in
          guard blendFromPresentation,
            let layer = rig.channel(
              track.node,
              animationChannel: channel
            ),
            let presentation = layer.presentation()
          else { return nil }
          return (track.node, presentation.transform)
        }
      )
      let presentedOpacities: [NexiNodeID: Float] = Dictionary(
        uniqueKeysWithValues: clip.opacityTracks.compactMap { track in
          guard blendFromPresentation,
            let presentation = rig.visibilityLayer(track.node)?
              .presentation()
          else { return nil }
          return (track.node, presentation.opacity)
        }
      )
      rig.clearAnimations(on: channel)
      if case .action = channel {
        rig.animateContactShadow(for: clip)
      }
      for track in clip.transformTracks {
        guard
          let layer = rig.channel(
            track.node,
            animationChannel: channel
          )
        else { continue }
        let authored = track.keyframes.map {
          NSValue(caTransform3D: NexiRig.transform($0.value))
        }
        let animation = CAKeyframeAnimation(keyPath: "transform")
        if let presented = presentedTransforms[track.node] {
          let blend = min(0.18, 0.12 / clip.duration)
          animation.values =
            [
              NSValue(caTransform3D: presented)
            ] + authored
          animation.keyTimes =
            [0]
            + track.keyframes.map {
              NSNumber(value: blend + (1 - blend) * $0.time)
            }
          animation.timingFunctions =
            [
              timingFunction(.easeOut)
            ]
            + track.keyframes.dropLast().map {
              timingFunction($0.timing)
            }
        } else {
          animation.values = authored
          animation.keyTimes = track.keyframes.map {
            NSNumber(value: $0.time)
          }
          animation.timingFunctions = track.keyframes.dropLast().map {
            timingFunction($0.timing)
          }
        }
        configure(animation, clip: clip)
        layer.transform = CATransform3DIdentity
        layer.add(animation, forKey: "nexi.\(clip.id).transform")
      }

      for track in clip.opacityTracks {
        guard let layer = rig.visibilityLayer(track.node) else { continue }
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        let authored = track.keyframes.map(\.value)
        if let presented = presentedOpacities[track.node] {
          let blend = min(0.18, 0.12 / clip.duration)
          animation.values = [presented] + authored
          animation.keyTimes =
            [0]
            + track.keyframes.map {
              NSNumber(value: blend + (1 - blend) * $0.time)
            }
          animation.timingFunctions =
            [timingFunction(.easeOut)]
            + track.keyframes.dropLast().map {
              timingFunction($0.timing)
            }
        } else {
          animation.values = authored
          animation.keyTimes = track.keyframes.map {
            NSNumber(value: $0.time)
          }
          animation.timingFunctions = track.keyframes.dropLast().map {
            timingFunction($0.timing)
          }
        }
        configure(animation, clip: clip)
        let channelName = channel == .ambient ? "ambient" : "action"
        layer.add(
          animation,
          forKey: "nexi.\(channelName).\(clip.id).opacity"
        )
      }
    }

    fileprivate static func configure(
      _ animation: CAKeyframeAnimation,
      clip: NexiClipDefinition
    ) {
      animation.duration = clip.duration
      animation.calculationMode = .linear
      animation.fillMode = .both
      animation.isRemovedOnCompletion = false
      if clip.loop == .forever {
        animation.repeatCount = .greatestFiniteMagnitude
      }
    }

    fileprivate static func timingFunction(
      _ timing: NexiTiming
    ) -> CAMediaTimingFunction {
      switch timing {
      case .linear:
        CAMediaTimingFunction(name: .linear)
      case .easeInOut:
        CAMediaTimingFunction(controlPoints: 0.42, 0, 0.28, 1)
      case .easeOut:
        CAMediaTimingFunction(controlPoints: 0.16, 0.78, 0.24, 1)
      case .spring:
        CAMediaTimingFunction(controlPoints: 0.18, 0.92, 0.24, 1)
      }
    }
  }

  @MainActor
  final class NexiCharacterControl: UIView {
    struct Configuration: Equatable {
      let scene: NexiSceneID
      let playbackMode: NexiPlaybackMode
      let suppressFlashing: Bool
    }

    private let rig = NexiRig(definition: NexiRigV5RuntimeBridge.runtimeRig)
    private var configuration: Configuration?
    private var scene = NexiSceneLibrary.definition(for: .emptyInbox)
    private var director = NexiSceneDirector(seed: 0x4E45_5849)
    private var behaviorDirector = NexiBehaviorDirector(seed: 0x4E45_5849_5633)
    private var lifeState: NexiLifeStateV5?
    private var idleTask: Task<Void, Never>?
    private var blinkTask: Task<Void, Never>?
    private var gazeTask: Task<Void, Never>?
    private var actionCleanupTask: Task<Void, Never>?
    private var sceneTransitionTask: Task<Void, Never>?
    private var sceneTransitionOverlay: CALayer?
    private var actionEndUptime: TimeInterval?
    private var remainingActionDuration: TimeInterval?
    private var actionOwnsAttention = false
    private var hasPlayedIntro = false
    private var isPlaybackRunning = false
    private var appliedPlaybackMode: NexiPlaybackMode?

    override init(frame: CGRect) {
      super.init(frame: frame)
      backgroundColor = .clear
      layer.addSublayer(rig.host)
      isUserInteractionEnabled = false
      isAccessibilityElement = true
      accessibilityTraits = [.image]
    }

    required init?(coder: NSCoder) {
      nil
    }

    deinit {
      idleTask?.cancel()
      blinkTask?.cancel()
      gazeTask?.cancel()
      actionCleanupTask?.cancel()
      sceneTransitionTask?.cancel()
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      rig.layout(in: bounds)
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      sceneTransitionOverlay?.frame = bounds
      CATransaction.commit()
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      refreshPlayback()
    }

    func apply(_ configuration: Configuration) {
      let sceneChanged = self.configuration?.scene != configuration.scene
      let shouldCrossfade =
        sceneChanged
        && self.configuration != nil
        && isPlaybackRunning
        && configuration.playbackMode == .playing
        && window != nil
        && !bounds.isEmpty
      if shouldCrossfade {
        captureSceneTransitionOverlay()
      }
      self.configuration = configuration

      if sceneChanged {
        stopScheduledWork(clearAction: true)
        isPlaybackRunning = false
        appliedPlaybackMode = nil
        rig.setPaused(true)
        scene = NexiSceneLibrary.definition(for: configuration.scene)
        let sessionSeed =
          Self.seed(for: configuration.scene)
          ^ UInt64.random(in: UInt64.min...UInt64.max)
        director = NexiSceneDirector(seed: sessionSeed)
        behaviorDirector = NexiBehaviorDirector(
          seed: sessionSeed ^ 0x5633_A11C_E5E1_2026
        )
        let now = ProcessInfo.processInfo.systemUptime
        let context = NexiBehaviorRuntimeProfile.context(
          for: configuration.scene
        )
        if var life = lifeState {
          NexiLifeReducerV5.reduce(
            &life,
            .contextChanged(context, at: now)
          )
          lifeState = life
        } else {
          lifeState = NexiLifeStateV5(
            context: context,
            seed: sessionSeed ^ 0x4C49_4645_5635_2026,
            at: now
          )
        }
        rig.configure(expression: scene.expression, prop: scene.prop)
        hasPlayedIntro = false
        actionOwnsAttention = false
      }
      refreshPlayback()
      if shouldCrossfade {
        fadeSceneTransitionOverlay()
      } else if sceneChanged {
        removeSceneTransitionOverlay()
      }
    }

    private func captureSceneTransitionOverlay() {
      layoutIfNeeded()

      let format = UIGraphicsImageRendererFormat()
      format.opaque = false
      format.scale = window?.screen.scale ?? UIScreen.main.scale
      let image = UIGraphicsImageRenderer(
        bounds: bounds,
        format: format
      ).image { context in
        (layer.presentation() ?? layer).render(in: context.cgContext)
      }

      sceneTransitionTask?.cancel()
      sceneTransitionOverlay?.removeFromSuperlayer()

      let overlay = CALayer()
      overlay.frame = bounds
      overlay.contents = image.cgImage
      overlay.contentsScale = format.scale
      overlay.contentsGravity = .resize
      overlay.opacity = 1
      overlay.zPosition = 1_000
      overlay.actions = [
        "bounds": NSNull(),
        "contents": NSNull(),
        "opacity": NSNull(),
        "position": NSNull(),
      ]
      layer.addSublayer(overlay)
      sceneTransitionOverlay = overlay
    }

    private func fadeSceneTransitionOverlay() {
      guard let overlay = sceneTransitionOverlay else { return }
      sceneTransitionTask?.cancel()

      overlay.opacity = 0
      let fade = CABasicAnimation(keyPath: "opacity")
      fade.fromValue = 1
      fade.toValue = 0
      fade.duration = 0.18
      fade.timingFunction = CAMediaTimingFunction(
        controlPoints: 0.20,
        0.75,
        0.30,
        1
      )
      overlay.add(fade, forKey: "nexi.scene.crossfade")

      sceneTransitionTask = Task { @MainActor [weak self, weak overlay] in
        try? await Task.sleep(for: .milliseconds(210))
        guard !Task.isCancelled,
          let self,
          self.sceneTransitionOverlay === overlay
        else { return }
        overlay?.removeFromSuperlayer()
        self.sceneTransitionOverlay = nil
        self.sceneTransitionTask = nil
      }
    }

    private func removeSceneTransitionOverlay() {
      sceneTransitionTask?.cancel()
      sceneTransitionTask = nil
      sceneTransitionOverlay?.removeFromSuperlayer()
      sceneTransitionOverlay = nil
    }

    private func refreshPlayback() {
      guard let configuredMode = configuration?.playbackMode else { return }
      let mode: NexiPlaybackMode =
        configuredMode == .playing && window == nil
        ? .suspended
        : configuredMode
      guard mode != appliedPlaybackMode else { return }
      appliedPlaybackMode = mode

      switch mode {
      case .playing:
        isPlaybackRunning = true
        rig.setPaused(false)
        startAmbientIfNeeded()
        if hasPlayedIntro {
          let now = ProcessInfo.processInfo.systemUptime
          let resumedDuration = resumeActionCleanupIfNeeded(now: now)
          scheduleMoment(
            after: NexiActionSchedule.delayBeforeNextMoment(
              idleDelay: director.nextIdleDelay(),
              pausedDuration: resumedDuration,
              deadline: actionEndUptime,
              now: now
            )
          )
        } else {
          hasPlayedIntro = true
          playAction(
            scene.intro,
            sparkleIntensity: 0.5,
            ownsAttention: true
          )
          scheduleMoment(
            after: scene.intro.duration + director.nextIdleDelay()
          )
        }
        if !actionOwnsAttention {
          scheduleBlink()
          scheduleGaze()
        }
      case .suspended:
        isPlaybackRunning = false
        pauseActionCleanup()
        idleTask?.cancel()
        blinkTask?.cancel()
        gazeTask?.cancel()
        rig.setPaused(true)
      case .staticPose:
        isPlaybackRunning = false
        stopScheduledWork(clearAction: false)
        removeSceneTransitionOverlay()
        rig.resetToBindPose(expression: scene.expression)
        hasPlayedIntro = false
      }
    }

    private func startAmbientIfNeeded() {
      guard
        rig.channel(.body, animationChannel: .ambient)?
          .animationKeys()?.isEmpty != false
      else { return }
      NexiAnimationCompiler.apply(
        scene.ambient,
        to: rig,
        channel: .ambient,
        blendFromPresentation: false
      )
    }

    private func scheduleMoment(after delay: TimeInterval) {
      idleTask?.cancel()
      guard isPlaybackRunning else { return }
      idleTask = Task { @MainActor [weak self] in
        do {
          try await Task.sleep(for: .seconds(delay))
        } catch {
          return
        }
        guard let self, self.isPlaybackRunning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let remaining = NexiActionSchedule.remainingDuration(
          pausedDuration: self.remainingActionDuration,
          deadline: self.actionEndUptime,
          now: now
        )
        if remaining > 0.02 {
          self.scheduleMoment(after: remaining + 0.03)
          return
        }
        let context = NexiBehaviorRuntimeProfile.context(
          for: self.scene.id
        )
        if var life = self.lifeState {
          if life.context == context {
            NexiLifeReducerV5.reduce(&life, .tick(at: now))
          } else {
            NexiLifeReducerV5.reduce(
              &life,
              .contextChanged(context, at: now)
            )
          }
          self.lifeState = life
        }
        if let event = self.behaviorDirector.nextEvent(
          in: context,
          at: now
        ) {
          let story = NexiSceneCatalogV4.definition(
            for: event.behaviorID
          )
          if let story {
            self.rig.prepareProp(
              NexiV4RuntimePropResolver.resolve(
                story,
                fallback: self.scene.prop
              )
            )
          } else {
            self.rig.prepareProp(self.scene.prop)
          }
          let plan = self.lifeState.map {
            NexiLifePlannerV5.plan(
              for: event,
              storyID: story?.id,
              from: $0,
              at: now
            )
          }
          let executionEvent =
            plan.map {
              Self.applying($0, to: event)
            } ?? event
          let authoredClip = NexiBehaviorClipResolver.resolve(
            executionEvent,
            in: self.scene
          )
          let clip = NexiOrganicMotionV5.compile(
            authoredClip,
            event: executionEvent,
            story: story
          )
          if var life = self.lifeState, let plan {
            NexiLifeReducerV5.reduce(
              &life,
              .performed(
                event: executionEvent,
                storyID: story?.id,
                expressiveSide: plan.expressiveSide
              )
            )
            self.lifeState = life
          }
          self.playAction(
            clip,
            sparkleIntensity: Self.sparkleIntensity(
              for: executionEvent
            ),
            ownsAttention: executionEvent.eventClass == .hero
              || executionEvent.eventClass == .rare
          )
          let fatigue = self.lifeState?.physiology.fatigue ?? 0
          self.scheduleMoment(
            after: clip.duration
              + executionEvent.suggestedRest * (0.92 + fatigue * 0.38)
          )
        } else {
          // The production catalog always resolves. This fallback keeps
          // previews safe if a future catalog is temporarily incomplete.
          let clip = self.director.nextMoment(from: self.scene)
          self.playAction(
            clip,
            sparkleIntensity: 0.32,
            ownsAttention: true
          )
          self.scheduleMoment(
            after: clip.duration + self.director.nextIdleDelay()
          )
        }
      }
    }

    private func scheduleBlink() {
      blinkTask?.cancel()
      guard isPlaybackRunning, scene.expression != .sleepy else { return }
      let delay = director.nextBlinkDelay()
      blinkTask = Task { @MainActor [weak self] in
        do {
          try await Task.sleep(for: .seconds(delay))
        } catch {
          return
        }
        guard let self, self.isPlaybackRunning else { return }
        self.rig.blink(double: self.director.shouldDoubleBlink())
        self.scheduleBlink()
      }
    }

    private func scheduleGaze() {
      gazeTask?.cancel()
      guard isPlaybackRunning, scene.expression != .sleepy else { return }
      let delay = director.nextGazeDelay()
      gazeTask = Task { @MainActor [weak self] in
        do {
          try await Task.sleep(for: .seconds(delay))
        } catch {
          return
        }
        guard let self, self.isPlaybackRunning else { return }
        let vector = self.director.nextGazeVector()
        self.rig.gaze(x: vector.x, y: vector.y)
        do {
          try await Task.sleep(
            for: .seconds(self.director.nextGazeHold())
          )
        } catch {
          return
        }
        guard self.isPlaybackRunning else { return }
        self.rig.settleGaze()
        self.scheduleGaze()
      }
    }

    private func playAction(
      _ clip: NexiClipDefinition,
      sparkleIntensity: Float,
      ownsAttention: Bool = false
    ) {
      actionCleanupTask?.cancel()
      actionOwnsAttention = ownsAttention
      if ownsAttention {
        blinkTask?.cancel()
        gazeTask?.cancel()
        blinkTask = nil
        gazeTask = nil
        rig.settleGaze()
      }
      NexiAnimationCompiler.apply(
        clip,
        to: rig,
        channel: .action,
        blendFromPresentation: true
      )
      actionEndUptime = ProcessInfo.processInfo.systemUptime + clip.duration
      remainingActionDuration = nil
      scheduleActionCleanup(after: clip.duration)
      rig.fireSparkles(
        intensity: sparkleIntensity,
        suppressFlashing: configuration?.suppressFlashing == true
      )
    }

    private func scheduleActionCleanup(after duration: TimeInterval) {
      actionCleanupTask?.cancel()
      guard duration > 0 else {
        rig.clearAnimations(on: .action)
        advanceLifeStateToNow()
        actionEndUptime = nil
        remainingActionDuration = nil
        actionOwnsAttention = false
        return
      }
      actionCleanupTask = Task { @MainActor [weak self] in
        do {
          try await Task.sleep(for: .seconds(duration + 0.02))
        } catch {
          return
        }
        guard let self else { return }
        self.rig.clearAnimations(on: .action)
        self.advanceLifeStateToNow()
        self.actionEndUptime = nil
        self.remainingActionDuration = nil
        let shouldResumeAttention = self.actionOwnsAttention
        self.actionOwnsAttention = false
        if shouldResumeAttention, self.isPlaybackRunning {
          self.scheduleBlink()
          self.scheduleGaze()
        }
      }
    }

    private func pauseActionCleanup() {
      actionCleanupTask?.cancel()
      actionCleanupTask = nil
      remainingActionDuration = NexiActionSchedule.remainingDuration(
        pausedDuration: remainingActionDuration,
        deadline: actionEndUptime,
        now: ProcessInfo.processInfo.systemUptime
      )
      actionEndUptime = nil
    }

    @discardableResult
    private func resumeActionCleanupIfNeeded(
      now: TimeInterval
    ) -> TimeInterval? {
      guard let remaining = remainingActionDuration else { return nil }
      remainingActionDuration = nil
      actionEndUptime = now + remaining
      scheduleActionCleanup(after: remaining)
      return remaining
    }

    private func stopScheduledWork(clearAction: Bool) {
      idleTask?.cancel()
      blinkTask?.cancel()
      gazeTask?.cancel()
      actionCleanupTask?.cancel()
      idleTask = nil
      blinkTask = nil
      gazeTask = nil
      actionCleanupTask = nil
      actionEndUptime = nil
      remainingActionDuration = nil
      actionOwnsAttention = false
      if clearAction {
        rig.clearAnimations(on: .action)
        rig.clearAnimations(on: .ambient)
        rig.settleGaze()
      }
    }

    private static func seed(for scene: NexiSceneID) -> UInt64 {
      scene.rawValue.utf8.reduce(UInt64(0x4E45_5849)) {
        ($0 &* 1_099_511_628_211) ^ UInt64($1)
      }
    }

    private func advanceLifeStateToNow() {
      guard var life = lifeState else { return }
      NexiLifeReducerV5.reduce(
        &life,
        .tick(at: ProcessInfo.processInfo.systemUptime)
      )
      lifeState = life
    }

    private static func applying(
      _ plan: NexiLifePlanV5,
      to event: NexiBehaviorEvent
    ) -> NexiBehaviorEvent {
      NexiBehaviorEvent(
        sequence: event.sequence,
        behaviorID: event.behaviorID,
        eventClass: event.eventClass,
        context: event.context,
        variation: NexiBehaviorVariation(
          speed: min(
            max(event.variation.speed * plan.speedScale, 0.5),
            1.5
          ),
          amplitude: min(
            max(
              event.variation.amplitude * plan.amplitudeScale,
              0.25
            ),
            2
          ),
          isMirrored: plan.shouldMirrorDominantRig
        ),
        issuedAt: event.issuedAt,
        suggestedRest: event.suggestedRest
      )
    }

    private static func sparkleIntensity(
      for event: NexiBehaviorEvent
    ) -> Float {
      let base: Float
      switch event.eventClass {
      case .micro:
        base = 0
      case .behavior:
        base = 0.08
      case .hero:
        base = 0.28
      case .rare:
        base = 0.46
      }
      let amplitude = Float(
        min(max(event.variation.amplitude, 0.7), 1.25)
      )
      return min(0.58, base * amplitude)
    }
  }
#endif
