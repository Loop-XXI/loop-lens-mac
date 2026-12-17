import AppKit
import ScreenCaptureKit
import Vision

// A wake event cannot override a separate user switch or an explicit pause.
struct CaptureGate {
    var paused = true
    var screensAsleep = false
    var sessionInactive = false
    var allowsCapture: Bool { !paused && !screensAsleep && !sessionInactive }
    // The settings button is never a capture request, even if access
    // changed while the user was clicking it. Only a later Show Sats starts.
    mutating func updatePermission(approved:Bool, waiting:inout Bool) {
        paused = true; waiting = !approved
    }
}

// All mutable frame state is confined to queue. One frame being read and at most one waiting.
final class FrameReader: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label:"com.loopxxi.lens.frames",qos:.userInitiated)
    private let size:CGSize
    private let publish:(Scan) -> Void
    private let lighting: LabelLighting?
    private let ended:() -> Void
    private var newest:CVPixelBuffer?
    // During recognition a visually quiet frame is still the freshest evidence,
    // but it need not trigger another recognition unless the result is stale.
    private var validationOnly = false
    private let recognize: (CVPixelBuffer, CGSize) throws -> Scan
    private var epoch = 0
    private var reading = false, stopped = false
    private var wakeID = 0
    private var pendingAt: TimeInterval?
    private var promptDue = false, retryingError = false
    private var samples = [UInt32]()
    private var tileTimes = [TimeInterval]()
    private var quietChanges = [Int:Int]()
    private var firstChange = true
    private var lastNovelWake: TimeInterval = -.infinity
    private var sampledWidth = 0, sampledHeight = 0
    private var lastStart:TimeInterval = 0
    private var changedAt:TimeInterval = 0
    private var watched: [Mark] = []
    private var lastScan = Scan()
    private(set) var readCount = 0
    init(size:CGSize, publish:@escaping (Scan)->Void, ended:@escaping ()->Void,
         lighting: LabelLighting? = nil,
         recognize: @escaping (CVPixelBuffer, CGSize) throws -> Scan = { pixels, size in
             guard let grid = PixelGrid(pixels) else {return Scan(requiresClearance:true)}
             return try Reader.recognize(VNImageRequestHandler(cvPixelBuffer:pixels,options:[:]),size:size,grid:grid)
         }) {
        self.lighting = lighting
        self.size = size; self.publish = publish; self.ended = ended; self.recognize = recognize
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { ended() }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !stopped, type == .screen else {return}
        guard sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]])?.first,
              let raw = info[.status] as? Int else {invalidate();return}
        receive(SCFrameStatus(rawValue:raw),pixels:sample.imageBuffer)
    }
    func receive(_ status:SCFrameStatus?, pixels:CVPixelBuffer?) {
        guard !stopped else {return}
        guard let status else {invalidate();return}
        switch status {
        case .complete,.started:
            guard let pixels else {invalidate();return}
            accept(pixels)
        case .idle:break
        default:invalidate()
        }
    }
    func stop() {queue.async {self.stopped = true;self.invalidate()} }
    private func invalidate() {
        lighting?.replace(nil)
        epoch += 1; wakeID += 1; pendingAt = nil; lastStart = 0; changedAt = 0
        promptDue = false; retryingError = false; validationOnly = false
        lastNovelWake = -.infinity; firstChange = true; quietChanges.removeAll()
        newest = nil; samples = []; tileTimes = []; watched = []; lastScan = Scan(); publish(Scan())
    }
    // Compare a four-pixel RGB grid with the last significant sample. Comparing
    // only consecutive brightness levels loses slow fades and equal-luma edits.
    // A previously quiet tile can wake the reader even during nearby animation.
    private func changed(_ pixels: CVPixelBuffer, at now: TimeInterval) -> Bool {
        guard CVPixelBufferLockBaseAddress(pixels,.readOnly) == kCVReturnSuccess else {return true}
        defer {CVPixelBufferUnlockBaseAddress(pixels,.readOnly)}
        guard let raw = CVPixelBufferGetBaseAddress(pixels) else {return true}
        let h = CVPixelBufferGetHeight(pixels), w = CVPixelBufferGetWidth(pixels)
        let count = ((w+3)/4)*((h+3)/4), across = (w+95)/96
        let first = samples.count != count || w != sampledWidth || h != sampledHeight
        if first {
            samples = [UInt32](repeating:0,count:count)
            tileTimes = [TimeInterval](repeating:-1,count:across*((h+95)/96))
            quietChanges.removeAll()
            sampledWidth = w; sampledHeight = h
        }
        let rowBytes = CVPixelBufferGetBytesPerRow(pixels)
        lighting?.replace(LightGrid(base: raw, width: w, height: h, strideBytes: rowBytes, size: size))
        var diff = 0
        var tiles = [Int](repeating:0,count:tileTimes.count)
        samples.withUnsafeMutableBufferPointer { target in
            var i = 0
            for y in stride(from:0,to:h,by:4) {
                let row = raw.advanced(by:y*rowBytes), band = (y/96)*across
                for x in stride(from:0,to:w,by:4) {
                    let rgb = row.loadUnaligned(fromByteOffset:x*4,as:UInt32.self) & 0x00ff_ffff
                    let old = target[i]
                    if first {target[i] = rgb}
                    else if rgb != old && (abs(Int(rgb & 255)-Int(old & 255)) >= 8 ||
                        abs(Int((rgb >> 8) & 255)-Int((old >> 8) & 255)) >= 8 ||
                        abs(Int(rgb >> 16)-Int(old >> 16)) >= 8) {
                        target[i] = rgb; diff += 1; tiles[band+x/96] += 1
                    }
                    i += 1
                }
            }
        }
        guard first || diff >= 5 else {return false}
        // A moving object may light up a different quiet tile on every frame.
        // During sustained motion, fast-track a new area only if it stays put
        // through the next change elsewhere. Share one budget across all tiles.
        let onset = first || firstChange || now-changedAt >= 0.30
        firstChange = first
        let settled = quietChanges.reduce(0) { $0 + (tiles[$1.key] == 0 ? $1.value : 0) }
        quietChanges.removeAll(keepingCapacity:true)
        for i in tiles.indices where tiles[i] > 0 {
            if !onset && now-tileTimes[i] > 0.60 {quietChanges[i] = tiles[i]}
            tileTimes[i] = now
        }
        if onset {
            promptDue = true
        } else if settled >= 5 && now-lastNovelWake >= motionLimit {
            promptDue = true
            lastNovelWake = now
        }
        return true
    }
    // Use a fixed, in-memory reference from the last recognition, not the last
    // frame. Small compositor changes must not accumulate into undetected edits.
    private struct Mark {
        let price: Price
        let pixels: [UInt32]
        let columns: Int
        var missedOnce = false
        func matches(_ next: Mark, subtleChange: inout Bool) -> Bool {
            guard columns == next.columns, !pixels.isEmpty, pixels.count == next.pixels.count else { return false }
            for i in pixels.indices {
                let a = pixels[i], b = next.pixels[i]
                if a == b { continue }
                subtleChange = true
                // Compare RGB separately. Even a one-level shift can cross a
                // quantization boundary; a changed red digit still matters.
                if abs(Int(a & 255) - Int(b & 255)) >= 8 ||
                   abs(Int((a >> 8) & 255) - Int((b >> 8) & 255)) >= 8 ||
                   abs(Int((a >> 16) & 255) - Int((b >> 16) & 255)) >= 8 { return false }
            }
            return true
        }
    }
    private func marks(_ buffer: CVPixelBuffer, _ prices: [Price]) -> [Mark] {
        guard !prices.isEmpty, CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return [] }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return [] }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        let sx = CGFloat(w) / size.width, sy = CGFloat(h) / size.height
        return prices.map { price in
            let r = price.rect
            // Keep horizontal context for added digits. Do not sample the line
            // below the source, where a label or adjacent UI may be redrawn.
            let left = max(0, Int((r.minX - 4) * sx)), top = max(0, Int((size.height - r.maxY) * sy))
            let right = min(w, Int(ceil((r.maxX + 4) * sx))), bottom = min(h, Int(ceil((size.height - r.minY) * sy)))
            let width = max(0, right - left), height = max(0, bottom - top)
            // Sample every pixel in small type and bound memory on large headings.
            let step = max(1, (max(width, height) + 511) / 512, Int(ceil(sqrt(Double(width * height) / 16384))))
            let columns = (width + step - 1) / step
            var values = [UInt32]()
            values.reserveCapacity(columns * ((height + step - 1) / step))
            for y in stride(from: top, to: bottom, by: step) {
                for x in stride(from: left, to: right, by: step) {
                    values.append(base.loadUnaligned(fromByteOffset: y * row + x * 4, as: UInt32.self) & 0x00FF_FFFF)
                }
            }
            return Mark(price: price, pixels: values, columns: columns)
        }
    }
    private func verified(_ candidates: [Mark], against pixels: CVPixelBuffer, subtleChange: inout Bool) -> [Mark] {
        let current = marks(pixels, candidates.map { $0.price })
        return zip(candidates, current).compactMap { old, now in
            old.matches(now, subtleChange: &subtleChange) ? old : nil
        }
    }
    // The price can stay still while content appears under its label. Recheck
    // the available rectangles on the newest frame, even between OCR passes.
    private func refreshed(_ source:Scan, _ marks:[Mark], _ pixels:CVPixelBuffer) -> Scan {
        var fresh = source
        fresh.prices = marks.map { $0.price }
        if fresh.requiresClearance {
            let grid = PixelGrid(pixels)
            fresh.air = fresh.prices.compactMap { grid?.air(around:$0.rect,size:size,numericRuns:$0.numericRuns,dollarRuns:$0.dollarRuns) }
        }
        return fresh
    }
    private func output(_ scan:Scan) {
        guard scan != lastScan else {return}
        lastScan = scan; publish(scan)
    }
    func accept(_ pixels:CVPixelBuffer) {
        guard !stopped else {return}
        // Both sampling loops use a packed four-byte pixel and the reported stride.
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        guard CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA,
              !CVPixelBufferIsPlanar(pixels), width > 0, height > 0, stride > 0,
              width <= stride / 4, height <= CVPixelBufferGetDataSize(pixels) / stride else {
            invalidate(); return
        }
        var subtle = false
        let keep = verified(watched, against: pixels, subtleChange: &subtle)
        let priceChanged = keep.count != watched.count
        // Hide a price as soon as its pixels change, not because of an animation elsewhere.
        if priceChanged {
            promptDue = true
            watched = keep
        }
        if priceChanged || (lastScan.requiresClearance && !keep.isEmpty) {
            output(refreshed(lastScan,keep,pixels))
        }
        // A tiny difference keeps the current label visible but still requests
        // a rate-limited read, even if the coarse RGB grid saw nothing.
        let now = ProcessInfo.processInfo.systemUptime
        guard changed(pixels, at:now) || priceChanged || subtle else {
            // Even a change below the coarse motion threshold can affect an
            // in-flight digit. Verify recognition against the most recent frame.
            if reading && newest == nil { validationOnly = true }
            if reading || newest != nil { newest = pixels }
            return
        }
        validationOnly = false
        changedAt = now
        newest = pixels
        schedule()
    }
    // A display with no matches gets another chance sooner during sustained
    // video. Stable labels do not need to be read on every animation tick.
    private var motionLimit: TimeInterval { watched.isEmpty ? 0.95 : 2.5 }
    private func schedule() {
        guard !reading, !stopped, newest != nil else {return}
        let now = ProcessInfo.processInfo.systemUptime
        // Never postpone an early read for a new area, edit or retry. Rate-limit
        // sustained motion separately and keep only one recognition in flight.
        let steady = min(changedAt + 0.22, lastStart + motionLimit)
        let due = max(lastStart + 0.24, promptDue ? changedAt + 0.035 : steady)
        if let existing = pendingAt, existing <= due {return}
        wakeID += 1
        let wake = wakeID
        pendingAt = due
        queue.asyncAfter(deadline:.now()+max(0,due-now)) { [weak self] in
            guard let self, self.wakeID == wake else {return}
            self.pendingAt = nil
            guard !self.stopped, let pixels = self.newest else {return}
            let time = ProcessInfo.processInfo.systemUptime
            if !self.promptDue && time-self.changedAt < 0.215 &&
                time-self.lastStart < self.motionLimit {self.schedule(); return}
            self.promptDue = false; self.quietChanges.removeAll(keepingCapacity:true)
            self.newest = nil; self.reading = true; self.lastStart = time; self.readCount += 1
            let observed = self.epoch
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                guard let self else {return}
                let attempt = autoreleasepool { try? self.recognize(pixels, self.size) }
                let result = attempt ?? Scan(requiresClearance:true)
                self.queue.async {
                    self.reading = false
                    defer {self.schedule()}
                    guard !self.stopped, self.epoch == observed else { return }
                    let latest = self.newest
                    if self.validationOnly { self.validationOnly = false; self.newest = nil }
                    let originals = self.marks(pixels, result.prices)
                    var subtle = false
                    var active = latest.map { self.verified(originals, against: $0, subtleChange: &subtle) } ?? originals
                    if subtle, self.newest == nil { self.newest = latest }
                    // An exception on the first still frame otherwise leaves it
                    // blank indefinitely. Retry once, never loop on a valid empty scan.
                    let retryError = attempt == nil && self.watched.isEmpty && !self.retryingError
                    self.retryingError = retryError
                    var retry = active.count != originals.count || retryError
                    // One missed read during unrelated motion is not a removal.
                    // Only unchanged marks survive accept(); never retain a conflicting
                    // result, a second miss, or a mark from a stopped/blank stream.
                    for var previous in self.watched where !previous.missedOnce {
                        // If OCR saw a line here but rejected the amount (for
                        // example after a currency suffix appeared), believe it.
                        if result.lines.contains(where: { $0.intersects(previous.price.rect) }) ||
                           result.prices.contains(where: { $0.rect.intersects(previous.price.rect) }) { continue }
                        previous.missedOnce = true
                        active.append(previous)
                        retry = true
                    }
                    if retry {
                        self.newest = latest ?? pixels
                        self.promptDue = true
                    }
                    self.watched = active
                    self.output(self.refreshed(result,active,latest ?? pixels))
                }
            }
        }
    }
}

@MainActor final class DisplaySession {
    let id: CGDirectDisplayID
    let overlay: Overlay
    let stream: SCStream
    let reader: FrameReader
    init(display:SCDisplay, frame:CGRect, exclude:[SCRunningApplication], output:@escaping (Scan)->Void, failure:@escaping ()->Void) throws {
        id = display.displayID; overlay = Overlay(frame:frame)
        let filter = SCContentFilter(display:display,excludingApplications:exclude,exceptingWindows:[])
        let config = SCStreamConfiguration()
        let scale = min(CGFloat(filter.pointPixelScale), max(1,3840/max(frame.width,frame.height)))
        config.width = Int(round(frame.width*scale));config.height = Int(round(frame.height*scale))
        config.minimumFrameInterval = CMTime(value:1,timescale:6)
        config.queueDepth = 5;config.pixelFormat = kCVPixelFormatType_32BGRA
        config.capturesAudio = false;config.showsCursor = false
        reader = FrameReader(size:frame.size,publish:output,ended:failure,lighting:overlay.lighting)
        stream = SCStream(filter:filter,configuration:config,delegate:reader)
        try stream.addStreamOutput(reader,type:.screen,sampleHandlerQueue:reader.queue)
    }
    func stop() {
        reader.stop();overlay.clear();stream.stopCapture(completionHandler:{_ in})
    }
}
