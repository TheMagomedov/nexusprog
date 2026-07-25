import Flutter
import UIKit

final class NativeGlassEffectViewFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    if let values = args as? [String: Any],
       let mode = values["mode"] as? String {
      switch mode {
      case "systemTabBar":
        return NativeLiquidTabBarPlatformView(
          frame: frame,
          viewIdentifier: viewId,
          arguments: values,
          messenger: messenger
        )
      case "glassButton":
        return NativeLiquidGlassButtonPlatformView(
          frame: frame,
          viewIdentifier: viewId,
          arguments: values,
          messenger: messenger
        )
      case "glassSegmented":
        return NativeLiquidGlassSegmentedPlatformView(
          frame: frame,
          viewIdentifier: viewId,
          arguments: values,
          messenger: messenger
        )
      case "glassSurface":
        return NativeLiquidGlassSurfacePlatformView(
          frame: frame,
          arguments: values
        )
      default:
        break
      }
    }
    return NativeGlassEffectView(frame: frame, arguments: args)
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

/// A complete native tab bar. When the app is built with the iOS 26 SDK,
/// UIKit supplies the real Liquid Glass material, vibrancy and interaction.
/// Flutter only owns the pages and mirrors the selected index over the channel.
final class NativeLiquidTabBarPlatformView: NSObject,
  FlutterPlatformView,
  UITabBarDelegate,
  UIGestureRecognizerDelegate {
  private let containerView = UIView()
  private let tabBar = UITabBar()
  private let channel: FlutterMethodChannel
  private var tabItems: [UITabBarItem] = []
  private var avatarTask: URLSessionDataTask?
  private var lastDraggedIndex: Int?

  init(
    frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments: [String: Any],
    messenger: FlutterBinaryMessenger
  ) {
    channel = FlutterMethodChannel(
      name: "nexus/liquid_tab_bar/\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    containerView.frame = frame
    configureTabBar()
    apply(arguments: arguments)
    configureChannel()
  }

  deinit {
    avatarTask?.cancel()
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView {
    containerView
  }

  private func configureTabBar() {
    containerView.backgroundColor = .clear
    containerView.isOpaque = false

    tabBar.frame = containerView.bounds
    tabBar.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    tabBar.backgroundColor = .clear
    tabBar.isOpaque = false
    tabBar.isTranslucent = true
    tabBar.itemPositioning = .fill
    tabBar.delegate = self

    // Keep UIKit's native background and selection indicator untouched. The
    // appearance below only tightens title typography, so UIKit 26 can still
    // render the real floating Liquid Glass material and interaction.
    tabItems = [
      makeItem(title: "Звонки", image: "phone", selectedImage: "phone.fill", tag: 0),
      makeItem(
        title: "Чаты",
        image: "bubble.left",
        selectedImage: "bubble.left.fill",
        tag: 1
      ),
      makeItem(
        title: "Контакты",
        image: "person.2",
        selectedImage: "person.2.fill",
        tag: 2
      ),
      makeItem(
        title: "Группы",
        image: "person.3",
        selectedImage: "person.3.fill",
        tag: 3
      ),
      makeItem(
        title: "Профиль",
        image: "person.crop.circle",
        selectedImage: "person.crop.circle.fill",
        tag: 4
      ),
    ]
    tabBar.setItems(tabItems, animated: false)
    configureTabTitleTypography()

    let dragRecognizer = UILongPressGestureRecognizer(
      target: self,
      action: #selector(handleLongPressDrag(_:))
    )
    dragRecognizer.minimumPressDuration = 0.22
    dragRecognizer.allowableMovement = .greatestFiniteMagnitude
    dragRecognizer.cancelsTouchesInView = false
    dragRecognizer.delegate = self
    tabBar.addGestureRecognizer(dragRecognizer)

    containerView.addSubview(tabBar)
  }

  private func configureTabTitleTypography() {
    // Five Russian titles fit comfortably on compact iPhones at this size.
    // Configure every layout because UIKit can switch between stacked and
    // inline variants as the available size and device traits change.
    let standardAppearance = tabBar.standardAppearance.copy()
    configure(
      itemAppearance: standardAppearance.stackedLayoutAppearance,
      fontSize: 6.8
    )
    configure(
      itemAppearance: standardAppearance.inlineLayoutAppearance,
      fontSize: 6.6
    )
    configure(
      itemAppearance: standardAppearance.compactInlineLayoutAppearance,
      fontSize: 6.6
    )
    standardAppearance.stackedItemPositioning = .fill
    standardAppearance.stackedItemWidth = 0
    standardAppearance.stackedItemSpacing = 0
    tabBar.standardAppearance = standardAppearance

    // A nil scroll-edge appearance automatically falls back to standard. If
    // UIKit supplied one, preserve it and adjust only its title typography.
    if #available(iOS 15.0, *),
       let existingScrollEdgeAppearance = tabBar.scrollEdgeAppearance {
      let scrollEdgeAppearance = existingScrollEdgeAppearance.copy()
      configure(
        itemAppearance: scrollEdgeAppearance.stackedLayoutAppearance,
        fontSize: 6.8
      )
      configure(
        itemAppearance: scrollEdgeAppearance.inlineLayoutAppearance,
        fontSize: 6.6
      )
      configure(
        itemAppearance: scrollEdgeAppearance.compactInlineLayoutAppearance,
        fontSize: 6.6
      )
      scrollEdgeAppearance.stackedItemPositioning = .fill
      scrollEdgeAppearance.stackedItemWidth = 0
      scrollEdgeAppearance.stackedItemSpacing = 0
      tabBar.scrollEdgeAppearance = scrollEdgeAppearance
    }
  }

  private func configure(
    itemAppearance: UITabBarItemAppearance,
    fontSize: CGFloat
  ) {
    setTitleFont(
      UIFont.systemFont(ofSize: fontSize, weight: .medium),
      for: itemAppearance.normal
    )
    setTitleFont(
      UIFont.systemFont(ofSize: fontSize, weight: .semibold),
      for: itemAppearance.selected
    )
    setTitleFont(
      UIFont.systemFont(ofSize: fontSize, weight: .medium),
      for: itemAppearance.disabled
    )
    setTitleFont(
      UIFont.systemFont(ofSize: fontSize, weight: .semibold),
      for: itemAppearance.focused
    )
  }

  private func setTitleFont(
    _ font: UIFont,
    for stateAppearance: UITabBarItemStateAppearance
  ) {
    var attributes = stateAppearance.titleTextAttributes
    attributes[.font] = font
    attributes[.kern] = -0.12
    stateAppearance.titleTextAttributes = attributes
  }

  private func makeItem(
    title: String,
    image: String,
    selectedImage: String,
    tag: Int
  ) -> UITabBarItem {
    let item = UITabBarItem(
      title: title,
      image: UIImage(systemName: image),
      selectedImage: UIImage(systemName: selectedImage)
    )
    item.tag = tag
    return item
  }

  private func configureChannel() {
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }

      switch call.method {
      case "update":
        if let arguments = call.arguments as? [String: Any] {
          self.apply(arguments: arguments)
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func apply(arguments: [String: Any]) {
    if let value = arguments["selectedIndex"] as? NSNumber {
      setSelectedIndex(value.intValue)
    }
    if let value = arguments["unreadCount"] as? NSNumber {
      setUnreadCount(value.intValue)
    }
    if let avatarUrl = arguments["avatarUrl"] as? String {
      setAvatar(urlString: avatarUrl)
    }
  }

  private func setSelectedIndex(_ index: Int) {
    guard tabItems.indices.contains(index) else { return }
    tabBar.selectedItem = tabItems[index]
  }

  private func setUnreadCount(_ count: Int) {
    guard tabItems.indices.contains(1) else { return }
    tabItems[1].badgeValue = count > 0 ? (count > 99 ? "99+" : "\(count)") : nil
  }

  private func setAvatar(urlString: String) {
    avatarTask?.cancel()
    guard !urlString.isEmpty, let url = URL(string: urlString) else {
      restoreProfileSymbol()
      return
    }

    avatarTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
      guard let self,
            let data,
            let image = UIImage(data: data) else { return }
      let avatar = self.circularAvatar(from: image, size: CGSize(width: 25, height: 25))
      DispatchQueue.main.async {
        guard self.tabItems.indices.contains(4) else { return }
        let original = avatar.withRenderingMode(.alwaysOriginal)
        self.tabItems[4].image = original
        self.tabItems[4].selectedImage = original
      }
    }
    avatarTask?.resume()
  }

  private func restoreProfileSymbol() {
    guard tabItems.indices.contains(4) else { return }
    tabItems[4].image = UIImage(systemName: "person.crop.circle")
    tabItems[4].selectedImage = UIImage(systemName: "person.crop.circle.fill")
  }

  private func circularAvatar(from image: UIImage, size: CGSize) -> UIImage {
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { _ in
      let rect = CGRect(origin: .zero, size: size)
      UIBezierPath(ovalIn: rect).addClip()

      let scale = max(size.width / image.size.width, size.height / image.size.height)
      let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
      let drawRect = CGRect(
        x: (size.width - drawSize.width) / 2,
        y: (size.height - drawSize.height) / 2,
        width: drawSize.width,
        height: drawSize.height
      )
      image.draw(in: drawRect)
    }
  }

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    notifyFlutter(index: item.tag)
  }

  @objc private func handleLongPressDrag(_ recognizer: UILongPressGestureRecognizer) {
    switch recognizer.state {
    case .began, .changed:
      guard !tabItems.isEmpty, tabBar.bounds.width > 0 else { return }
      let location = recognizer.location(in: tabBar)
      let itemWidth = tabBar.bounds.width / CGFloat(tabItems.count)
      let rawIndex = Int(floor(location.x / itemWidth))
      let index = min(max(rawIndex, 0), tabItems.count - 1)

      if recognizer.state == .began {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
      }
      guard lastDraggedIndex != index else { return }

      lastDraggedIndex = index
      tabBar.selectedItem = tabItems[index]
      UISelectionFeedbackGenerator().selectionChanged()
      notifyFlutter(index: index)
    case .ended, .cancelled, .failed:
      lastDraggedIndex = nil
    default:
      break
    }
  }

  private func notifyFlutter(index: Int) {
    channel.invokeMethod("tabSelected", arguments: ["index": index])
  }

  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    true
  }
}

/// A passive system glass surface intended to sit behind Flutter content.
/// UIKit owns the complete material and capsule rendering on iOS 26.
final class NativeLiquidGlassSurfacePlatformView: NSObject, FlutterPlatformView {
  private let effectView: UIVisualEffectView

  init(frame: CGRect, arguments: [String: Any]) {
    let requestedCornerRadius = max(
      0,
      (arguments["cornerRadius"] as? NSNumber)?.doubleValue ?? 999
    )
    let effect: UIVisualEffect
    if #available(iOS 26.0, *) {
      let glassEffect = UIGlassEffect(style: .regular)
      glassEffect.isInteractive = false
      effect = glassEffect
    } else {
      effect = UIBlurEffect(style: .systemMaterial)
    }

    effectView = UIVisualEffectView(effect: effect)
    super.init()

    effectView.frame = frame
    effectView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    effectView.isUserInteractionEnabled = false

    if let value = arguments["darkMode"] as? NSNumber {
      effectView.overrideUserInterfaceStyle = value.boolValue ? .dark : .light
    }

    if #available(iOS 26.0, *) {
      effectView.cornerConfiguration = .capsule(
        maximumRadius: CGFloat(requestedCornerRadius)
      )
    } else {
      effectView.layer.cornerRadius = CGFloat(requestedCornerRadius)
      effectView.layer.cornerCurve = .continuous
      effectView.clipsToBounds = true
    }
  }

  func view() -> UIView {
    effectView
  }
}

/// A native icon button backed by UIButton.Configuration. On iOS 26 UIKit
/// renders the button with the system Liquid Glass material and interaction.
/// Earlier releases receive a configuration-based or classic UIKit fallback.
final class NativeLiquidGlassButtonPlatformView: NSObject, FlutterPlatformView {
  private let containerView = UIView()
  private let fallbackMaterialView = UIVisualEffectView(
    effect: UIBlurEffect(style: .systemThinMaterial)
  )
  private let button = UIButton(type: .system)
  private let badgeLabel = UILabel()
  private let channel: FlutterMethodChannel
  private let longPressRecognizer = UILongPressGestureRecognizer()

  private var symbolName = "plus"
  private var title: String?
  private var accessibilityTitle: String?
  private var badgeText: String?
  private var showsTitle = false
  private var isProminent = false
  private var controlTintColor: UIColor?
  private var requestedControlSize: CGFloat?
  private var explicitSymbolPointSize: CGFloat?

  init(
    frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments: [String: Any],
    messenger: FlutterBinaryMessenger
  ) {
    channel = FlutterMethodChannel(
      name: "nexus/liquid_glass_button/\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    containerView.frame = frame
    configureView()
    apply(arguments: arguments)
    configureChannel()
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView {
    containerView
  }

  private func configureView() {
    containerView.backgroundColor = .clear
    containerView.isOpaque = false
    containerView.clipsToBounds = false

    fallbackMaterialView.translatesAutoresizingMaskIntoConstraints = false
    fallbackMaterialView.isUserInteractionEnabled = false
    fallbackMaterialView.isHidden = true
    fallbackMaterialView.layer.cornerCurve = .continuous
    fallbackMaterialView.clipsToBounds = true
    containerView.addSubview(fallbackMaterialView)

    button.translatesAutoresizingMaskIntoConstraints = false
    button.accessibilityTraits.insert(.button)
    button.isExclusiveTouch = true
    if #available(iOS 13.4, *) {
      button.isPointerInteractionEnabled = true
    }
    button.addTarget(self, action: #selector(handlePress), for: .touchUpInside)
    button.addTarget(
      self,
      action: #selector(handleFallbackPressBegan),
      for: [.touchDown, .touchDragEnter]
    )
    button.addTarget(
      self,
      action: #selector(handleFallbackPressEnded),
      for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit]
    )
    longPressRecognizer.addTarget(
      self,
      action: #selector(handleLongPress(_:))
    )
    longPressRecognizer.minimumPressDuration = 0.38
    longPressRecognizer.cancelsTouchesInView = true
    longPressRecognizer.isEnabled = false
    button.addGestureRecognizer(longPressRecognizer)
    containerView.addSubview(button)

    badgeLabel.translatesAutoresizingMaskIntoConstraints = false
    badgeLabel.backgroundColor = .systemRed
    badgeLabel.textColor = .white
    badgeLabel.font = .systemFont(ofSize: 11, weight: .bold)
    badgeLabel.textAlignment = .center
    badgeLabel.adjustsFontSizeToFitWidth = true
    badgeLabel.minimumScaleFactor = 0.72
    badgeLabel.layer.cornerRadius = 9
    badgeLabel.layer.masksToBounds = true
    badgeLabel.isAccessibilityElement = false
    badgeLabel.isHidden = true
    containerView.addSubview(badgeLabel)

    NSLayoutConstraint.activate([
      fallbackMaterialView.leadingAnchor.constraint(
        equalTo: containerView.leadingAnchor
      ),
      fallbackMaterialView.trailingAnchor.constraint(
        equalTo: containerView.trailingAnchor
      ),
      fallbackMaterialView.topAnchor.constraint(equalTo: containerView.topAnchor),
      fallbackMaterialView.bottomAnchor.constraint(
        equalTo: containerView.bottomAnchor
      ),
      button.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
      button.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
      button.topAnchor.constraint(equalTo: containerView.topAnchor),
      button.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
      badgeLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 18),
      badgeLabel.widthAnchor.constraint(greaterThanOrEqualTo: badgeLabel.heightAnchor),
      badgeLabel.topAnchor.constraint(equalTo: containerView.topAnchor, constant: -2),
      badgeLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: 2),
    ])
  }

  private func configureChannel() {
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }

      switch call.method {
      case "update":
        if let arguments = call.arguments as? [String: Any] {
          self.apply(arguments: arguments)
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func apply(arguments: [String: Any]) {
    if let value = arguments["darkMode"] as? NSNumber {
      let style: UIUserInterfaceStyle = value.boolValue ? .dark : .light
      containerView.overrideUserInterfaceStyle = style
      button.overrideUserInterfaceStyle = style
    }
    if let value = arguments["symbol"] as? String, !value.isEmpty {
      symbolName = value
    }
    if arguments.keys.contains("title") {
      title = Self.optionalString(arguments["title"])
    }
    if arguments.keys.contains("tooltip") {
      accessibilityTitle = Self.optionalString(arguments["tooltip"])
    }
    if let value = arguments["showsTitle"] as? NSNumber {
      showsTitle = value.boolValue
    }
    if let value = arguments["prominent"] as? NSNumber {
      isProminent = value.boolValue
    }
    if let value = arguments["enabled"] as? NSNumber {
      button.isEnabled = value.boolValue
    }
    if let value = arguments["longPressEnabled"] as? NSNumber {
      longPressRecognizer.isEnabled = value.boolValue
    }
    if let value = arguments["tintColor"] as? NSNumber {
      controlTintColor = UIColor(argb: value.uint32Value)
        .adaptedSystemTintIfKnown()
    } else if arguments.keys.contains("tintColor") {
      controlTintColor = nil
    }
    if let value = arguments["size"] as? NSNumber {
      requestedControlSize = CGFloat(truncating: value)
    }
    if let value = arguments["symbolPointSize"] as? NSNumber {
      explicitSymbolPointSize = CGFloat(truncating: value)
    } else if let value = arguments["iconSize"] as? NSNumber {
      explicitSymbolPointSize = CGFloat(truncating: value)
    }

    if arguments.keys.contains("badgeText") {
      badgeText = Self.optionalString(arguments["badgeText"])
      if badgeText == nil, arguments.keys.contains("badge") {
        badgeText = Self.optionalString(arguments["badge"])
      }
    } else if arguments.keys.contains("badge") {
      badgeText = Self.optionalString(arguments["badge"])
    } else if let count = arguments["badgeCount"] as? NSNumber {
      badgeText = count.intValue > 0 ? "\(count.intValue)" : nil
    }

    applyButtonConfiguration()
    applyBadge()
  }

  private func applyButtonConfiguration() {
    let symbolPointSize: CGFloat
    if let explicitSymbolPointSize {
      symbolPointSize = max(12, min(explicitSymbolPointSize, 36))
    } else if let requestedControlSize {
      symbolPointSize = max(17, min(requestedControlSize * 0.42, 28))
    } else {
      symbolPointSize = 21
    }

    let symbolConfiguration = UIImage.SymbolConfiguration(
      pointSize: symbolPointSize,
      weight: .semibold
    )
    let image = UIImage(
      systemName: symbolName,
      withConfiguration: symbolConfiguration
    ) ?? UIImage(systemName: "questionmark", withConfiguration: symbolConfiguration)

    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      var configuration: UIButton.Configuration = isProminent
        ? .prominentGlass()
        : .glass()
      configure(
        &configuration,
        image: image,
        symbolConfiguration: symbolConfiguration,
        usesSystemGlass: true
      )
      button.configuration = configuration
      setFallbackMaterialVisible(false)
    } else {
      applyFallbackButtonConfiguration(
        image: image,
        symbolConfiguration: symbolConfiguration
      )
    }
    #else
    applyFallbackButtonConfiguration(
      image: image,
      symbolConfiguration: symbolConfiguration
    )
    #endif

    button.accessibilityLabel = accessibilityTitle ?? title ?? symbolName
    resetFallbackPressState(animated: false)
  }

  private func applyFallbackButtonConfiguration(
    image: UIImage?,
    symbolConfiguration: UIImage.SymbolConfiguration
  ) {
    if #available(iOS 15.0, *) {
      var configuration: UIButton.Configuration = isProminent ? .filled() : .plain()
      configure(
        &configuration,
        image: image,
        symbolConfiguration: symbolConfiguration,
        usesSystemGlass: false
      )
      button.configuration = configuration
      setFallbackMaterialVisible(!isProminent)
    } else {
      button.setImage(image, for: .normal)
      button.setTitle(showsTitle ? title : nil, for: .normal)
      let foregroundColor: UIColor = isProminent
        ? .white
        : (controlTintColor ?? .label)
      button.tintColor = foregroundColor
      button.setTitleColor(foregroundColor, for: .normal)
      button.setTitleColor(
        foregroundColor.withAlphaComponent(0.44),
        for: .disabled
      )
      button.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
      button.titleLabel?.lineBreakMode = .byTruncatingTail
      button.backgroundColor = isProminent
        ? (controlTintColor ?? .systemBlue)
        : .clear
      button.layer.cornerRadius = effectiveControlHeight / 2
      button.layer.cornerCurve = .continuous
      button.layer.masksToBounds = true
      setFallbackMaterialVisible(!isProminent)
    }
  }

  @available(iOS 15.0, *)
  private func configure(
    _ configuration: inout UIButton.Configuration,
    image: UIImage?,
    symbolConfiguration: UIImage.SymbolConfiguration,
    usesSystemGlass: Bool
  ) {
    configuration.title = showsTitle ? title : nil
    configuration.image = image
    configuration.preferredSymbolConfigurationForImage = symbolConfiguration
    configuration.imagePlacement = .leading
    configuration.imagePadding = showsTitle && title != nil ? 7 : 0
    configuration.cornerStyle = .capsule
    configuration.buttonSize = configurationSize
    configuration.titleAlignment = .center
    configuration.titleLineBreakMode = .byTruncatingTail

    if isProminent {
      configuration.baseBackgroundColor = controlTintColor ?? .systemBlue
      // Let the system derive a high-contrast foreground for prominent glass.
      configuration.baseForegroundColor = nil
    } else {
      configuration.baseBackgroundColor = nil
      // A nil value lets iOS 26 choose the correct label color for the current
      // glass and accessibility contrast. Explicit tints remain opt-in.
      if let controlTintColor {
        configuration.baseForegroundColor = controlTintColor
      } else {
        configuration.baseForegroundColor = usesSystemGlass ? nil : .label
      }
    }
  }

  @available(iOS 15.0, *)
  private var configurationSize: UIButton.Configuration.Size {
    switch effectiveControlHeight {
    case ..<33:
      return .mini
    case ..<41:
      return .small
    case ..<54:
      return .medium
    default:
      return .large
    }
  }

  private var effectiveControlHeight: CGFloat {
    max(1, requestedControlSize ?? containerView.bounds.height)
  }

  private var usesSystemGlass: Bool {
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      return true
    }
    #endif
    return false
  }

  private func setFallbackMaterialVisible(_ visible: Bool) {
    fallbackMaterialView.isHidden = !visible
    fallbackMaterialView.layer.cornerRadius = effectiveControlHeight / 2
    fallbackMaterialView.alpha = button.isEnabled ? 1 : 0.52
  }

  @objc private func handleFallbackPressBegan() {
    guard !usesSystemGlass, button.isEnabled else { return }
    let pressedTransform = UIAccessibility.isReduceMotionEnabled
      ? CGAffineTransform.identity
      : CGAffineTransform(scaleX: 0.96, y: 0.96)
    UIView.animate(
      withDuration: 0.10,
      delay: 0,
      options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
    ) {
      self.button.transform = pressedTransform
      self.fallbackMaterialView.transform = pressedTransform
      self.fallbackMaterialView.alpha = 0.78
    }
  }

  @objc private func handleFallbackPressEnded() {
    resetFallbackPressState(animated: true)
  }

  private func resetFallbackPressState(animated: Bool) {
    guard !usesSystemGlass else { return }
    let changes = {
      self.button.transform = .identity
      self.fallbackMaterialView.transform = .identity
      self.fallbackMaterialView.alpha = self.button.isEnabled ? 1 : 0.52
    }
    guard animated else {
      changes()
      return
    }
    UIView.animate(
      withDuration: 0.18,
      delay: 0,
      options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut],
      animations: changes
    )
  }

  private func applyBadge() {
    let normalizedText = badgeText?.trimmingCharacters(in: .whitespacesAndNewlines)
    badgeLabel.text = normalizedText.map { "  \($0)  " }
    badgeLabel.isHidden = normalizedText?.isEmpty ?? true
    button.accessibilityValue = normalizedText.map { "\($0)" }
  }

  @objc private func handlePress() {
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    channel.invokeMethod("pressed", arguments: nil)
  }

  @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
    guard recognizer.state == .began, button.isEnabled else { return }
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    channel.invokeMethod("longPressed", arguments: nil)
  }

  private static func optionalString(_ value: Any?) -> String? {
    if value is NSNull || value == nil {
      return nil
    }
    if let string = value as? String {
      return string.isEmpty ? nil : string
    }
    if let number = value as? NSNumber {
      return number.stringValue
    }
    return nil
  }
}

/// Native two-option segmented control. The default UISegmentedControl
/// appearance intentionally remains untouched so the iOS 26 SDK supplies its
/// system Liquid Glass selection and morphing interaction.
final class NativeLiquidGlassSegmentedPlatformView: NSObject, FlutterPlatformView {
  private let containerView = UIView()
  private let segmentedControl = UISegmentedControl(items: [])
  private let channel: FlutterMethodChannel
  private var titles = ["Группы", "Каналы"]
  private var symbols = ["person.2.fill", "megaphone.fill"]

  init(
    frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments: [String: Any],
    messenger: FlutterBinaryMessenger
  ) {
    channel = FlutterMethodChannel(
      name: "nexus/liquid_glass_segmented/\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    containerView.frame = frame
    configureView()
    apply(arguments: arguments)
    configureChannel()
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView {
    containerView
  }

  private func configureView() {
    containerView.backgroundColor = .clear
    containerView.isOpaque = false

    segmentedControl.translatesAutoresizingMaskIntoConstraints = false
    segmentedControl.backgroundColor = .clear
    segmentedControl.tintColor = .systemBlue
    segmentedControl.apportionsSegmentWidthsByContent = false
    segmentedControl.addTarget(
      self,
      action: #selector(handleChange),
      for: .valueChanged
    )
    containerView.addSubview(segmentedControl)

    NSLayoutConstraint.activate([
      segmentedControl.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
      segmentedControl.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
      segmentedControl.topAnchor.constraint(equalTo: containerView.topAnchor),
      segmentedControl.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
    ])
  }

  private func configureChannel() {
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }

      switch call.method {
      case "update":
        if let arguments = call.arguments as? [String: Any] {
          self.apply(arguments: arguments)
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func apply(arguments: [String: Any]) {
    var shouldRebuildSegments = segmentedControl.numberOfSegments != 2
    if let value = arguments["darkMode"] as? NSNumber {
      let style: UIUserInterfaceStyle = value.boolValue ? .dark : .light
      if containerView.overrideUserInterfaceStyle != style {
        containerView.overrideUserInterfaceStyle = style
        segmentedControl.overrideUserInterfaceStyle = style
        shouldRebuildSegments = true
      }
    }
    if let values = arguments["titles"] as? [String], values.count >= 2 {
      let newTitles = Array(values.prefix(2))
      if newTitles != titles {
        titles = newTitles
        shouldRebuildSegments = true
      }
    }
    if let values = arguments["symbols"] as? [String], values.count >= 2 {
      let newSymbols = Array(values.prefix(2))
      if newSymbols != symbols {
        symbols = newSymbols
        shouldRebuildSegments = true
      }
    }

    if shouldRebuildSegments {
      let previousSelection = segmentedControl.selectedSegmentIndex
      segmentedControl.removeAllSegments()
      for (index, title) in titles.enumerated() {
        let symbol = symbols.indices.contains(index) ? symbols[index] : ""
        let itemImage = makeSegmentImage(symbol: symbol, title: title)
        segmentedControl.insertSegment(with: itemImage, at: index, animated: false)
      }
      if titles.indices.contains(previousSelection) {
        segmentedControl.selectedSegmentIndex = previousSelection
      }
    }

    if let value = arguments["selectedIndex"] as? NSNumber {
      let index = value.intValue
      if titles.indices.contains(index) {
        segmentedControl.selectedSegmentIndex = index
      }
    } else if segmentedControl.selectedSegmentIndex == UISegmentedControl.noSegment {
      segmentedControl.selectedSegmentIndex = 0
    }

    if let value = arguments["enabled"] as? NSNumber {
      segmentedControl.isEnabled = value.boolValue
    }
  }

  private func makeSegmentImage(symbol: String, title: String) -> UIImage? {
    let font = UIFont.systemFont(ofSize: 15, weight: .semibold)
    let style = containerView.overrideUserInterfaceStyle
    let traits = style == .unspecified
      ? containerView.traitCollection
      : UITraitCollection(userInterfaceStyle: style)
    let contentColor = UIColor.label.resolvedColor(with: traits)
    let symbolConfiguration = UIImage.SymbolConfiguration(
      pointSize: 15,
      weight: .semibold
    )
    let symbolImage = UIImage(
      systemName: symbol,
      withConfiguration: symbolConfiguration
    )
    let text = title as NSString
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: contentColor,
    ]
    let textSize = text.size(withAttributes: attributes)
    let symbolSize = symbolImage?.size ?? .zero
    let spacing: CGFloat = symbolImage == nil ? 0 : 7
    let canvasSize = CGSize(
      width: ceil(symbolSize.width + spacing + textSize.width),
      height: ceil(max(symbolSize.height, textSize.height))
    )
    guard canvasSize.width > 0, canvasSize.height > 0 else { return nil }

    let format = UIGraphicsImageRendererFormat.default()
    format.opaque = false
    let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
    let renderedImage = renderer.image { _ in
      if let symbolImage {
        let symbolRect = CGRect(
          x: 0,
          y: (canvasSize.height - symbolSize.height) / 2,
          width: symbolSize.width,
          height: symbolSize.height
        )
        symbolImage.withTintColor(contentColor, renderingMode: .alwaysOriginal)
          .draw(in: symbolRect)
      }
      let textRect = CGRect(
        x: symbolSize.width + spacing,
        y: (canvasSize.height - textSize.height) / 2,
        width: textSize.width,
        height: textSize.height
      )
      text.draw(in: textRect, withAttributes: attributes)
    }.withRenderingMode(.alwaysOriginal)
    renderedImage.accessibilityLabel = title
    return renderedImage
  }

  @objc private func handleChange() {
    let index = segmentedControl.selectedSegmentIndex
    guard titles.indices.contains(index) else { return }
    UISelectionFeedbackGenerator().selectionChanged()
    channel.invokeMethod("changed", arguments: ["index": index])
  }
}

final class NativeGlassEffectView: NSObject, FlutterPlatformView {
  private let container = NativeGlassContainerView()

  init(frame: CGRect, arguments args: Any?) {
    super.init()
    container.frame = frame
    container.configure(arguments: args)
  }

  func view() -> UIView {
    container
  }
}

final class NativeGlassContainerView: UIView {
  private let effectView: UIVisualEffectView
  private let tintView = UIView()
  private let borderLayer = CAShapeLayer()
  private let highlightLayer = CAGradientLayer()
  private let topSheenLayer = CAGradientLayer()
  private let bottomPrismLayer = CAGradientLayer()
  private let innerRimLayer = CAShapeLayer()

  private var cornerRadius: CGFloat = 50
  private var glassTintColor = UIColor.black
  private var tintAlpha: CGFloat = 0.22
  private var borderAlpha: CGFloat = 0.30

  override init(frame: CGRect) {
    if #available(iOS 13.0, *) {
      effectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    } else {
      effectView = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    }
    super.init(frame: frame)
    setup()
  }

  required init?(coder: NSCoder) {
    if #available(iOS 13.0, *) {
      effectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    } else {
      effectView = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    }
    super.init(coder: coder)
    setup()
  }

  func configure(arguments args: Any?) {
    guard let dict = args as? [String: Any] else {
      applyStyle()
      return
    }

    if let value = dict["cornerRadius"] as? NSNumber {
      cornerRadius = CGFloat(truncating: value)
    }
    if let value = dict["glassOpacity"] as? NSNumber {
      tintAlpha = CGFloat(truncating: value)
    }
    if let value = dict["borderOpacity"] as? NSNumber {
      borderAlpha = CGFloat(truncating: value)
    }
    if let value = dict["glassColor"] as? NSNumber {
      glassTintColor = UIColor(argb: value.uint32Value)
    }
    applyStyle()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    effectView.frame = bounds
    tintView.frame = bounds
    highlightLayer.frame = bounds
    topSheenLayer.frame = bounds
    bottomPrismLayer.frame = CGRect(
      x: bounds.width * 0.07,
      y: bounds.height * 0.74,
      width: bounds.width * 0.86,
      height: bounds.height * 0.24
    )
    borderLayer.frame = bounds
    innerRimLayer.frame = bounds

    let path = UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath
    borderLayer.path = path
    innerRimLayer.path = path
    layer.cornerRadius = cornerRadius
    effectView.layer.cornerRadius = cornerRadius
    tintView.layer.cornerRadius = cornerRadius
  }

  private func setup() {
    isUserInteractionEnabled = false
    clipsToBounds = false
    backgroundColor = .clear

    layer.shadowColor = UIColor.black.cgColor
    layer.shadowOpacity = 0.30
    layer.shadowRadius = 18
    layer.shadowOffset = CGSize(width: 0, height: 10)

    effectView.clipsToBounds = true
    tintView.clipsToBounds = true
    tintView.isUserInteractionEnabled = false

    highlightLayer.startPoint = CGPoint(x: 0, y: 0)
    highlightLayer.endPoint = CGPoint(x: 1, y: 1)
    highlightLayer.colors = [
      UIColor.white.withAlphaComponent(0.22).cgColor,
      UIColor.white.withAlphaComponent(0.07).cgColor,
      UIColor.clear.cgColor,
    ]
    highlightLayer.locations = [0, 0.45, 1]

    topSheenLayer.startPoint = CGPoint(x: 0.12, y: 0)
    topSheenLayer.endPoint = CGPoint(x: 0.88, y: 1)
    topSheenLayer.colors = [
      UIColor.white.withAlphaComponent(0.30).cgColor,
      UIColor.white.withAlphaComponent(0.08).cgColor,
      UIColor.clear.cgColor,
    ]
    topSheenLayer.locations = [0, 0.22, 0.62]

    bottomPrismLayer.startPoint = CGPoint(x: 0, y: 0.5)
    bottomPrismLayer.endPoint = CGPoint(x: 1, y: 0.5)
    bottomPrismLayer.cornerRadius = 999
    bottomPrismLayer.masksToBounds = true
    bottomPrismLayer.colors = [
      UIColor.systemBlue.withAlphaComponent(0).cgColor,
      UIColor.cyan.withAlphaComponent(0.22).cgColor,
      UIColor.systemPurple.withAlphaComponent(0.20).cgColor,
      UIColor.systemPink.withAlphaComponent(0.14).cgColor,
      UIColor.systemOrange.withAlphaComponent(0.10).cgColor,
      UIColor.systemBlue.withAlphaComponent(0).cgColor,
    ]
    bottomPrismLayer.locations = [0, 0.24, 0.46, 0.64, 0.78, 1]

    borderLayer.fillColor = UIColor.clear.cgColor
    borderLayer.lineWidth = 1

    innerRimLayer.fillColor = UIColor.clear.cgColor
    innerRimLayer.lineWidth = 1
    innerRimLayer.strokeColor = UIColor.white.withAlphaComponent(0.10).cgColor

    addSubview(effectView)
    effectView.contentView.addSubview(tintView)
    effectView.contentView.layer.addSublayer(highlightLayer)
    effectView.contentView.layer.addSublayer(topSheenLayer)
    effectView.contentView.layer.addSublayer(bottomPrismLayer)
    layer.addSublayer(borderLayer)
    layer.addSublayer(innerRimLayer)
    applyStyle()
  }

  private func applyStyle() {
    tintView.backgroundColor = glassTintColor.withAlphaComponent(tintAlpha)
    borderLayer.strokeColor = UIColor.white.withAlphaComponent(borderAlpha).cgColor
    innerRimLayer.strokeColor = UIColor.white.withAlphaComponent(max(borderAlpha * 0.36, 0.08)).cgColor
    setNeedsLayout()
  }
}

private extension UIColor {
  convenience init(argb: UInt32) {
    let alpha = CGFloat((argb >> 24) & 0xff) / 255.0
    let red = CGFloat((argb >> 16) & 0xff) / 255.0
    let green = CGFloat((argb >> 8) & 0xff) / 255.0
    let blue = CGFloat(argb & 0xff) / 255.0
    self.init(red: red, green: green, blue: blue, alpha: alpha)
  }

  /// Flutter commonly sends Apple's documented light or dark RGB values as a
  /// fixed color. Convert those known values back to semantic system colors so
  /// UIKit can resolve light/dark and Increased Contrast variants itself.
  func adaptedSystemTintIfKnown() -> UIColor {
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    guard getRed(&red, green: &green, blue: &blue, alpha: &alpha),
          alpha > 0.98 else {
      return self
    }

    func matches(_ hex: UInt32, tolerance: CGFloat = 2.5 / 255) -> Bool {
      let targetRed = CGFloat((hex >> 16) & 0xff) / 255
      let targetGreen = CGFloat((hex >> 8) & 0xff) / 255
      let targetBlue = CGFloat(hex & 0xff) / 255
      return abs(red - targetRed) <= tolerance &&
        abs(green - targetGreen) <= tolerance &&
        abs(blue - targetBlue) <= tolerance
    }

    if matches(0x0A84FF) || matches(0x007AFF) { return .systemBlue }
    if matches(0xFF453A) || matches(0xFF3B30) { return .systemRed }
    if matches(0xFF9F0A) || matches(0xFF9500) { return .systemOrange }
    if matches(0x30D158) || matches(0x34C759) { return .systemGreen }
    if matches(0xFFD60A) || matches(0xFFCC00) { return .systemYellow }
    if matches(0xBF5AF2) || matches(0xAF52DE) { return .systemPurple }
    if matches(0x5E5CE6) || matches(0x5856D6) { return .systemIndigo }
    if matches(0xFF375F) || matches(0xFF2D55) { return .systemPink }
    if matches(0x64D2FF) || matches(0x5AC8FA) { return .systemTeal }
    return self
  }
}
