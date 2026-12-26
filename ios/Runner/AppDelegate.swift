import AVFoundation
import Security
import Flutter
import UIKit
import UserNotifications
import EventKit
import GoogleMaps
import CoreLocation
import ImageIO
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let assistantStorage = OrchardAssistantStorage()
  private let taskCalendar = OrchardTaskCalendar()
  private let geocoder = CLGeocoder()
  private let photoPicker = OrchardPhotoPicker()
  private let iconPicker = OrchardIconPicker()
  private var mapsConfigured = false
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let key = Bundle.main.object(forInfoDictionaryKey: "GoogleMapsAPIKey") as? String,
       !key.isEmpty, !key.hasPrefix("$(") {
      GMSServices.provideAPIKey(key)
      mapsConfigured = true
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OrchardMapServices")!
    let taskMediaChannel = FlutterMethodChannel(name: "orchard_atlas/task_media", binaryMessenger: registrar.messenger())
    taskMediaChannel.setMethodCallHandler { call, result in OrchardTaskMedia.handle(call, result: result) }
    let assistantChannel = FlutterMethodChannel(name: "orchard_atlas/assistant", binaryMessenger: registrar.messenger())
    assistantChannel.setMethodCallHandler { [weak self] call, result in
      self?.assistantStorage.handle(call, result: result)
    }
    let shareChannel = FlutterMethodChannel(name: "orchard_atlas/share", binaryMessenger: registrar.messenger())
    let recipeChannel = FlutterMethodChannel(name: "orchard_atlas/recipes", binaryMessenger: registrar.messenger())
    let shareHandler: FlutterMethodCallHandler = { call, result in
      if call.method == "link" {
        OrchardTaskMedia.handle(call, result: result)
        return
      }
      guard call.method == "shareText" || call.method == "share" else { result(FlutterMethodNotImplemented); return }
      guard let args = call.arguments as? [String: Any], let text = args["text"] as? String,
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= (call.method == "share" ? 100000 : 10000) else {
        result(FlutterError(code: "invalid_share", message: "Invalid find summary", details: nil)); return
      }
      let roots = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }.filter { $0.isKeyWindow }
      guard var presenter = roots.first?.rootViewController else { result(FlutterError(code: "share_unavailable", message: "Cannot open sharing", details: nil)); return }
      while let next = presenter.presentedViewController { presenter = next }
      var items: [Any] = [text]
      for photo in (args["photos"] as? [String] ?? []).prefix(3) {
        if let data = Data(base64Encoded: photo), let image = UIImage(data:data) { items.append(image) }
      }
      let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
      if let popover = sheet.popoverPresentationController {
        popover.sourceView = presenter.view
        popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
        popover.permittedArrowDirections = []
      }
      presenter.present(sheet, animated: true) { result(nil) }
    }
    shareChannel.setMethodCallHandler(shareHandler)
    recipeChannel.setMethodCallHandler(shareHandler)
    let photoChannel = FlutterMethodChannel(name: "orchard_atlas/photos", binaryMessenger: registrar.messenger())
    photoChannel.setMethodCallHandler { [weak self] call, result in
      if call.method == "recipeJpeg" {
        guard let bytes = call.arguments as? FlutterStandardTypedData,
              let original = UIImage(data: bytes.data),
              original.size.width * original.size.height <= 32000000,
              let jpeg = OrchardPhotoPicker.encode(original, 900, budget:192*1024)
        else { result(FlutterError(code:"photo_failed",message:"Invalid photo",details:nil)); return }
        result(FlutterStandardTypedData(bytes:jpeg))
        return
      }
      guard call.method == "capture", let self = self else { result(FlutterMethodNotImplemented); return }
      let args = call.arguments as? [String: Any]
      self.photoPicker.open(recipe: args?["recipe"] as? Bool ?? false, camera: args?["camera"] as? Bool ?? false, result: result)
    }
    let calendarChannel = FlutterMethodChannel(name: "orchard_atlas/calendar", binaryMessenger: registrar.messenger())
    calendarChannel.setMethodCallHandler { [weak self] call, result in
      self?.taskCalendar.handle(call, result: result)
    }
    let reminders = FlutterMethodChannel(name: "orchard_atlas/reminders", binaryMessenger: registrar.messenger())
    reminders.setMethodCallHandler { call, result in
      let center = UNUserNotificationCenter.current()
      if call.method == "clear" {
        center.removeAllPendingNotificationRequests(); center.removeAllDeliveredNotifications(); result(nil)
      } else if call.method == "permission" {
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in DispatchQueue.main.async { result(granted) } }
      } else if call.method == "replace", let args = call.arguments as? [String: Any],
          let orchard = args["orchard"] as? String, let rows = args["notifications"] as? [[String: Any]] {
        let prefix = "orchard/\(orchard)/"
        center.getPendingNotificationRequests { existing in
          center.removePendingNotificationRequests(withIdentifiers: existing.filter { $0.identifier.hasPrefix(prefix) }.map { $0.identifier })
          for row in rows.prefix(60) {
            guard let id = row["id"] as? String, let millis = row["time"] as? NSNumber else { continue }
            let date = Date(timeIntervalSince1970: millis.doubleValue / 1000)
            if date <= Date() { continue }
            let content = UNMutableNotificationContent()
            content.title = row["title"] as? String ?? "Orchard task"
            content.body = row["body"] as? String ?? "Task due"
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date), repeats: false)
            center.add(UNNotificationRequest(identifier: prefix + id, content: content, trigger: trigger))
          }
          DispatchQueue.main.async { result(nil) }
        }
      } else { result(FlutterMethodNotImplemented) }
    }
    let channel = FlutterMethodChannel(name: "orchard_atlas/map_services", binaryMessenger: registrar.messenger())
    let iconChannel = FlutterMethodChannel(name: "orchard_atlas/backup", binaryMessenger: registrar.messenger())
    iconChannel.setMethodCallHandler { [weak self] call, result in
      if call.method == "version" {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development build"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        result("\(name) (\(build))")
        return
      }
      if call.method == "searchIconImages" {
        let args = call.arguments as? [String: Any]
        guard let raw = args?["url"] as? String, let url = URL(string: raw),
          let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          url.scheme == "https", url.host == "www.google.com", url.path == "/search",
          parts.queryItems?.first(where: { $0.name == "tbm" })?.value == "isch",
          let query = parts.queryItems?.first(where: { $0.name == "q" })?.value,
          !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, query.count <= 200 else {
          result(FlutterError(code: "invalid_search", message: "Enter a valid Google image search", details: nil)); return
        }
        UIApplication.shared.open(url, options: [:]) { opened in
          if opened { result(nil) }
          else { result(FlutterError(code: "browser_unavailable", message: "Could not open your browser. Try again.", details: nil)) }
        }
        return
      }
      guard call.method == "importIcon", let self = self else { result(FlutterMethodNotImplemented); return }
      self.iconPicker.open(result)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "mapsConfigured": result(self.mapsConfigured)
      case "searchAddress":
        let arguments = call.arguments as? [String: Any]
        let query = (arguments?["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 500 else {
          result(FlutterError(code: "invalid_query", message: "Enter an address", details: nil))
          return
        }
        if self.geocoder.isGeocoding {
          result(FlutterError(code: "busy", message: "Address lookup is busy. Try again.", details: nil))
          return
        }
        self.geocoder.geocodeAddressString(query) { placemarks, error in
          if error != nil {
            result(FlutterError(code: "lookup_failed", message: "Address lookup failed. Check your connection or use coordinates.", details: nil))
            return
          }
          let matches: [[String: Any]] = (placemarks ?? []).prefix(5).compactMap { place in
            guard let coordinate = place.location?.coordinate else { return nil }
            let label = [place.name, place.locality, place.administrativeArea, place.country]
              .compactMap { $0 }.joined(separator: ", ")
            return ["label": label.isEmpty ? query : label,
                    "latitude": coordinate.latitude, "longitude": coordinate.longitude]
          }
          result(matches)
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
}


private final class OrchardIconPicker: NSObject, UIDocumentPickerDelegate {
  private var pending: FlutterResult?
  func open(_ result: @escaping FlutterResult) {
    guard pending == nil else { result(FlutterError(code: "busy", message: "An image picker is already open", details: nil)); return }
    let roots = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }.filter { $0.isKeyWindow }
    guard var presenter = roots.first?.rootViewController else { result(FlutterError(code: "picker_failed", message: "Could not open image picker", details: nil)); return }
    while let next = presenter.presentedViewController { presenter = next }
    let picker: UIDocumentPickerViewController
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: false)
    } else {
      picker = UIDocumentPickerViewController(documentTypes: ["public.image"], in: .open)
    }
    pending = result
    picker.delegate = self
    picker.allowsMultipleSelection = false
    presenter.present(picker, animated: true)
  }
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let result = pending; pending = nil; result?(nil)
  }
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let result = pending else { return }
    pending = nil
    guard let url = urls.first else { result(nil); return }
    DispatchQueue.global(qos: .userInitiated).async {
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      do {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        guard size <= 8 * 1024 * 1024,
          let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = props[kCGImagePropertyPixelWidth] as? Int,
          let height = props[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0, width <= 16384, height <= 16384, Int64(width) * Int64(height) <= 64000000 else { throw NSError(domain: "icon", code: 1) }
        func thumbnail(_ pixels: Int) -> Data? {
          guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
          return UIImage(cgImage: image).pngData()
        }
        guard var png = thumbnail(96) else { throw NSError(domain: "icon", code: 2) }
        if png.count > 32768 { guard let smaller = thumbnail(64) else { throw NSError(domain: "icon", code: 3) }; png = smaller }
        guard png.count <= 32768 else { throw NSError(domain: "icon", code: 4) }
        DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: png)) }
      } catch {
        DispatchQueue.main.async { result(FlutterError(code: "icon_failed", message: "Choose a valid image under 8 MB (up to 64 megapixels).", details: nil)) }
      }
    }
  }
}

private final class OrchardPhotoPicker: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
  private var pending: FlutterResult?
  static func encode(_ original: UIImage, _ side: CGFloat, budget: Int) -> Data? {
      let ratio = min(1, side / max(original.size.width, original.size.height))
      let size = CGSize(width: max(1,original.size.width*ratio), height: max(1,original.size.height*ratio))
      let format = UIGraphicsImageRendererFormat(); format.scale = 1
      let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in original.draw(in: CGRect(origin: .zero, size: size)) }
      for quality in stride(from: 0.85, through: 0.25, by: -0.1) {
        if let data = image.jpegData(compressionQuality: quality), data.count <= budget { return data }
      }
      return nil
    }
  private var recipe = false
  func open(recipe: Bool, camera: Bool, result: @escaping FlutterResult) {
    guard pending == nil else { result(FlutterError(code: "busy", message: "Photo picker already open", details: nil)); return }
    let source: UIImagePickerController.SourceType = camera ? .camera : .photoLibrary
    guard UIImagePickerController.isSourceTypeAvailable(source) else { result(FlutterError(code: "unavailable", message: "Camera or gallery unavailable", details: nil)); return }
    let roots = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }.filter { $0.isKeyWindow }
    guard var presenter = roots.first?.rootViewController else { result(FlutterError(code: "unavailable", message: "Cannot open photo picker", details: nil)); return }
    while let next = presenter.presentedViewController { presenter = next }
    self.recipe = recipe
    pending = result
    let picker = UIImagePickerController(); picker.sourceType = source; picker.delegate = self
    presenter.present(picker, animated: true)
  }
  func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
    let reply = pending; pending = nil; picker.dismiss(animated: true) { reply?(nil) }
  }
  func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
    let reply = pending; pending = nil
    guard let original = info[.originalImage] as? UIImage else { picker.dismiss(animated: true); reply?(FlutterError(code: "photo_failed", message: "Invalid photo", details: nil)); return }
    guard let image = Self.encode(original, recipe ? 900 : 1280,budget:(recipe ? 192 : 512)*1024), let thumbnail = Self.encode(original,160,budget:32*1024) else {
      picker.dismiss(animated:true); reply?(FlutterError(code:"photo_failed",message:"Photo too large",details:nil)); return
    }
    picker.dismiss(animated: true) { reply?(["image":FlutterStandardTypedData(bytes:image),"thumbnail":FlutterStandardTypedData(bytes:thumbnail)]) }
  }
}

/// Google calendars added to iOS Settings are synchronized by the system.
private final class OrchardTaskCalendar {
  private let store = EKEventStore()
  private let defaults = UserDefaults.standard
  private var allowed: Bool {
    let status = EKEventStore.authorizationStatus(for: .event)
    if #available(iOS 17.0, *) { return status == .fullAccess }
    return status == .authorized
  }
  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "calendars" && !allowed {
      let callback: (Bool, Error?) -> Void = { granted, _ in
        DispatchQueue.main.async {
          if granted { self.perform(call, result: result) }
          else { result(FlutterError(code: "calendar_permission", message: "Allow full Calendar access in iOS Settings to connect Google Calendar.", details: nil)) }
        }
      }
      if #available(iOS 17.0, *) { store.requestFullAccessToEvents(completion: callback) }
      else { store.requestAccess(to: .event, completion: callback) }
      return
    }
    perform(call, result: result)
  }
  private func perform(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let scope = args["scope"] as? String ?? ""
    let key = "orchard-calendar/\(scope)"
    if call.method == "selected" { result(defaults.string(forKey: key)); return }
    guard allowed else { result(FlutterError(code: "calendar_permission", message: "Calendar access has been revoked.", details: nil)); return }
    do {
      switch call.method {
      case "calendars":
        result(store.calendars(for: .event).filter { $0.allowsContentModifications }.map {
          ["id": $0.calendarIdentifier, "name": $0.title, "account": $0.source.title]
        })
      case "select":
        let next = args["calendar"] as? String
        if let next = next {
          guard let calendar = store.calendar(withIdentifier: next), calendar.allowsContentModifications else {
            result(FlutterError(code: "calendar_missing", message: "Choose a writable calendar.", details: nil)); return
          }
        }
        if defaults.string(forKey: key) != next {
          if let old = defaults.string(forKey: key) { try replace(scope, calendarID: old, rows: []) }
          defaults.set(next, forKey: key)
        }
        result(nil)
      case "replace":
        if let calendar = defaults.string(forKey: key) {
          try replace(scope, calendarID: calendar, rows: args["events"] as? [[String: Any]] ?? [])
        }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    } catch { result(FlutterError(code: "calendar_sync", message: error.localizedDescription, details: nil)) }
  }
  private func replace(_ scope: String, calendarID: String, rows: [[String: Any]]) throws {
    guard let calendar = store.calendar(withIdentifier: calendarID), calendar.allowsContentModifications else {
      throw NSError(domain: "OrchardAtlas", code: 1, userInfo: [NSLocalizedDescriptionKey: "The selected calendar is unavailable. Reconnect in Settings."])
    }
    let key = "orchard-events/\(scope)/\(calendarID)"
    var saved = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    let marker = "[OrchardAtlas:\(scope)]"
    let desired = Set(rows.compactMap { $0["id"] as? String })
    for id in Array(saved.keys) where !desired.contains(id) {
      if let event = store.event(withIdentifier: saved[id]!), event.calendar.calendarIdentifier == calendarID, event.notes?.contains(marker) == true {
        try store.remove(event, span: .thisEvent, commit: true)
      }
      saved.removeValue(forKey: id); defaults.set(saved, forKey: key)
    }
    for row in rows {
      guard let id = row["id"] as? String, let title = row["title"] as? String,
        let start = row["start"] as? NSNumber, let end = row["end"] as? NSNumber else { continue }
      let token = "\(marker)/\(id)"
      let startDate = Date(timeIntervalSince1970: start.doubleValue / 1000)
      let endDate = Date(timeIntervalSince1970: end.doubleValue / 1000)
      var event = saved[id].flatMap { store.event(withIdentifier: $0) }
      if event?.calendar.calendarIdentifier != calendarID || event?.notes?.contains(marker) != true { event = nil }
      // Recover a save interrupted before the local identifier was recorded.
      if event == nil {
        let predicate = store.predicateForEvents(withStart: startDate, end: endDate, calendars: [calendar])
        event = store.events(matching: predicate).first { $0.notes?.hasSuffix(token) == true }
      }
      let target = event ?? EKEvent(eventStore: store)
      let notes = "\(row["description"] as? String ?? "")\n\(marker)\n\(token)"
      if target.title == title && target.notes == notes && target.startDate == startDate && target.endDate == endDate { continue }
      target.calendar = calendar; target.title = title; target.notes = notes
      target.isAllDay = true; target.timeZone = TimeZone(secondsFromGMT: 0)
      target.startDate = startDate; target.endDate = endDate; target.alarms = []
      try store.save(target, span: .thisEvent, commit: true)
      saved[id] = target.eventIdentifier; defaults.set(saved, forKey: key)
    }
  }
}


/// Personal credentials are never included in the JSON orchard/Drive archive.
private final class OrchardAssistantStorage {
  private func query(_ user: String) -> [String: Any] {
    return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "OrchardAtlas.OpenAI.v1", kSecAttrAccount as String: user]
  }
  private func inboxURL() throws -> URL {
    var folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("AssistantInbox", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues(); values.isExcludedFromBackup = true; try folder.setResourceValues(values)
    return folder.appendingPathComponent("links.json")
  }
  private func rows() throws -> [[String: String]] {
    let url = try inboxURL()
    if !FileManager.default.fileExists(atPath: url.path) { return [] }
    return try JSONDecoder().decode([[String: String]].self, from: Data(contentsOf: url))
  }
  private func write(_ rows: [[String: String]]) throws {
    try JSONEncoder().encode(rows).write(to: inboxURL(), options: [.atomic, .completeFileProtection])
  }
  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    do {
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "loadSettings":
        guard let user = args["userId"] as? String, !user.isEmpty else { throw NSError(domain: "assistant", code: 1) }
        var q = query(user); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &value)
        if status == errSecItemNotFound { result(nil); return }
        guard status == errSecSuccess, let data = value as? Data else { throw NSError(domain: "assistant", code: Int(status)) }
        result(try JSONSerialization.jsonObject(with: data))
      case "saveSettings":
        guard let user = args["userId"] as? String, !user.isEmpty, let key = args["apiKey"] as? String, !key.isEmpty, key.count <= 1000, let model = args["model"] as? String, !model.isEmpty, model.count <= 100 else { throw NSError(domain: "assistant", code: 2) }
        let data = try JSONSerialization.data(withJSONObject: ["apiKey": key, "model": model])
        let q = query(user)
        var status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
          var add = q; add[kSecValueData as String] = data; add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
          status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NSError(domain: "assistant", code: Int(status)) }; result(nil)
      case "clearSettings":
        guard let user = args["userId"] as? String else { throw NSError(domain: "assistant", code: 3) }
        let status = SecItemDelete(query(user) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw NSError(domain: "assistant", code: Int(status)) }; result(nil)
      case "readInbox": result(try rows())
      case "addLink":
        guard let text = args["text"] as? String, text.count <= 10000, text.range(of: "https?://", options: [.regularExpression, .caseInsensitive]) != nil else { throw NSError(domain: "assistant", code: 4) }
        var data = try rows()
        if !data.contains(where: { $0["text"] == text }) {
          guard data.count < 50 else { throw NSError(domain: "assistant", code: 5) }
          data.append(["id": UUID().uuidString.lowercased(), "text": text]); try write(data)
        }; result(nil)
      case "dismissLink":
        let id = args["id"] as? String; try write(rows().filter { $0["id"] != id }); result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    } catch { result(FlutterError(code: "assistant_storage", message: "Could not access secure settings or shared links", details: nil)) }
  }
}


private enum OrchardTaskMedia {
  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "open" || call.method == "link" {
      guard let args = call.arguments as? [String: Any], let text = args["url"] as? String,
        let url = URL(string: text), ["http", "https"].contains(url.scheme ?? ""), url.host != nil, url.user == nil, url.password == nil else {
        result(FlutterError(code: "task_link", message: "Invalid task link", details: nil)); return
      }
      UIApplication.shared.open(url, options: [:]) { opened in
        result(opened ? nil : FlutterError(code: "task_link", message: "Could not open link", details: nil))
      }; return
    }
    guard ["image", "videoFrame"].contains(call.method), let typed = call.arguments as? FlutterStandardTypedData, typed.data.count <= 12 * 1024 * 1024 else {result(FlutterMethodNotImplemented); return}
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let image: UIImage
        if call.method == "videoFrame" {
          let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
          defer {try? FileManager.default.removeItem(at: file)}
          try typed.data.write(to: file, options: .completeFileProtection)
          let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
          generator.appliesPreferredTrackTransform = true
          generator.maximumSize = CGSize(width: 192, height: 192)
          image = UIImage(cgImage: try generator.copyCGImage(at: .zero, actualTime: nil))
        } else {
          guard let source = CGImageSourceCreateWithData(typed.data as CFData, nil), let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 192, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else {throw NSError(domain: "task_image", code: 1)}
          image = UIImage(cgImage: cg)
        }
        guard let data = image.jpegData(compressionQuality: 0.8), data.count <= 32768 else {throw NSError(domain: "task_image", code: 2)}
        DispatchQueue.main.async {result(FlutterStandardTypedData(bytes: data))}
      } catch {DispatchQueue.main.async {result(FlutterError(code: "task_image", message: "Could not use this media. Try another image or the gallery.", details: nil))}}
    }
  }
}
