import AppKit
import Vision

// Known-price contact sheet; never read a live display in a test.
@MainActor func checkContactSheet() throws {
  let rows: [(String, Double, Fiat)] = [
    ("$12.50", 12.5, .usd), ("US$500", 500, .usd), ("€79,90", 79.9, .eur), ("£32.50", 32.5, .gbp),
    ("C$10.99", 10.99, .cad), ("A$49.95", 49.95, .aud), ("CHF 99.90", 99.9, .chf),
    ("JPY 12,500", 12500, .jpy), ("1.299,95 €", 1299.95, .eur), ("$24.95 CAD", 24.95, .cad),
    ("−$19.95", -19.95, .usd), ("($20.00)", -20, .usd), ("$2.00−", -2, .usd),
    ("12,50− EUR", -12.5, .eur), ("(-$10) CAD", -10, .cad), ("CHF 1’234.50", 1234.5, .chf),
    ("$10–20 MXN", 0, .usd), ("$10 (tax included) (MXN)", 0, .usd), ("HK$50", 0, .usd),
    ("¥300 (CNY)", 0, .usd), ("Order 12345", 0, .usd), ("20% off", 0, .usd), ("$25 NZD", 0, .usd),
    ("$100 USDC", 0, .usd),
  ]
  let size = CGSize(width: 920, height: 1200)
  let w = 460.0
  let h = 100.0
  var right = 0
  var miss = 0
  var wrong = 0
  var extra = 0
  var reject = 0
  for scale in [1, 2] {
    for fontSize in [16, 24] {
      let ctx = CGContext(
        data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale,
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
      NSColor.white.setFill()
      CGRect(origin: .zero, size: size).fill()
      for (i, item) in rows.enumerated() {
        let x = CGFloat(i % 2) * w + 30
        let y = size.height - CGFloat(i / 2) * h - 60
        let text = NSAttributedString(
          string: item.0,
          attributes: [
            .font: NSFont.systemFont(ofSize: CGFloat(fontSize), weight: .medium),
            .foregroundColor: NSColor.black,
          ])
        text.draw(at: CGPoint(x: x, y: y))
      }
      NSGraphicsContext.restoreGraphicsState()
      let image = ctx.makeImage()!
      let input = VNImageRequestHandler(cgImage: image, options: [:])
      let scan = try Reader.recognize(input, size: size)
      let details = VNRecognizeTextRequest()
      details.recognitionLevel = .accurate
      details.usesLanguageCorrection = false
      details.recognitionLanguages = ["en-US"]
      try input.perform([details])
      for (i, item) in rows.enumerated() {
        let rect = CGRect(
          x: CGFloat(i % 2) * w, y: size.height - CGFloat(i / 2 + 1) * h, width: w, height: h)
        let labels = scan.prices.filter { rect.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
        let ocr = (details.results ?? []).filter {
          rect.contains(
            CGPoint(x: $0.boundingBox.midX * size.width, y: $0.boundingBox.midY * size.height))
        }.compactMap { $0.topCandidates(1).first?.string }
        if labels.isEmpty {
          if item.1 == 0 {
            reject += 1
            continue
          }
          miss += 1
        } else if item.1 == 0 {
          extra += 1
        } else if labels.count == 1 && labels[0].amount == item.1 && labels[0].currency == item.2 {
          right += 1
          continue
        } else {
          wrong += 1
        }
        print(
          "\(scale)x/\(fontSize)", item.0, "OCR", ocr, "output",
          labels.map { "\($0.amount) \($0.currency.rawValue)" })
      }
    }
  }
  check(
    right == 64 && miss == 0 && wrong == 0 && reject == 32 && extra == 0,
    "synthetic contact sheet at 1x/2x, 16pt and 24pt")
  print(
    "PASS: 96 cells: correct price \(right)/64, omitted \(miss), incorrect \(wrong), controls suppressed \(reject)/32, false positives \(extra)"
  )
}
