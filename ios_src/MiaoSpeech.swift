// 用 iPhone 自带的朗读把一段字读成 WAV，对应安卓的 SysTts.kt。Dart 那边再转成 MP3。
// WAV 自己写：系统给的声音有时是小数格式、有时是整数格式，交给系统的写文件接口对不上会直接闪退。
import AVFoundation

final class MiaoSpeech: @unchecked Sendable {
  static let shared = MiaoSpeech()
  private let line = DispatchQueue(label: "miao.tts", qos: .userInitiated)  // 一次只读一段

  /// 普通话：用户在 设置 → 辅助功能 里下过更好听的就用最好的那个，没下过就用系统默认的
  private static func voice() -> AVSpeechSynthesisVoice? {
    AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.language == "zh-CN" && $0.quality != .default }
      .max { $0.quality.rawValue < $1.quality.rawValue }
      ?? AVSpeechSynthesisVoice(language: "zh-CN")
  }

  static func status() -> [String: Bool] {
    ["ok": !AVSpeechSynthesisVoice.speechVoices().isEmpty, "zh": voice() != nil]
  }

  /// 安卓的 1.0 是正常速度，iPhone 的正常是 0.5，而且往上走一点点就快很多
  private static func speed(_ m: Double) -> Float {
    let base = AVSpeechUtteranceDefaultSpeechRate
    let x = Float(min(3, max(0.3, m)))
    // 在模拟器里量过：0.5 是原速，往上每加 0.06 快三成多，往下慢得少，所以两头的斜度不一样
    let v = x <= 1 ? base - (1 - x) * 0.87 : base + (x - 1) * 0.17
    return min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, v))
  }

  func toFile(_ text: String, _ path: String, rate: Double, pitch: Double, _ r: Reply) {
    line.async {
      r.send(MiaoSpeech.make(text, path, rate: rate, pitch: pitch))
    }
  }

  private static func make(_ text: String, _ path: String, rate: Double, pitch: Double) -> Bool {
    let s = String(text.prefix(4000)).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty, MiaoFiles.inHome(path), let wav = WavFile(path) else { return false }
    let u = AVSpeechUtterance(string: s)
    u.voice = voice()
    u.rate = speed(rate)
    u.pitchMultiplier = Float(min(2, max(0.5, pitch)))
    let job = SpeechJob(wav)
    let synth = AVSpeechSynthesizer()
    DispatchQueue.main.async {
      synth.write(u) { job.take($0) }
    }
    // 一般一千字十几秒能读完；慢的多等一会。
    // 一秒一秒地数：切出去被系统停住的时间不算，不然一回来就当超时了
    var ok = false
    for _ in 0..<(60 + s.count / 5) {
      ok = job.done.wait(timeout: .now() + .seconds(1)) == .success
      if ok { break }
    }
    job.stop()
    DispatchQueue.main.async { _ = synth.stopSpeaking(at: .immediate) }
    return wav.close() && ok
  }
}

/// 正在读的一段
private final class SpeechJob: @unchecked Sendable {
  let done = DispatchSemaphore(value: 0)
  private let wav: WavFile
  private let io = DispatchQueue(label: "miao.tts.io")
  private var ending: DispatchWorkItem?
  private var left = 0  // 再安静几下（一下 0.4 秒）就当读完
  private var heard = false
  private var over = false

  init(_ wav: WavFile) {
    self.wav = wav
  }

  /// 系统一小块一小块地给声音，给一块空的表示读完了。
  /// 有的系统版本每句后面都给一块空的，所以空的来了再等一下；也有读完不吭声的，久了没动静就当读完
  func take(_ b: AVAudioBuffer) {
    io.sync {
      if over { return }
      if let p = b as? AVAudioPCMBuffer, p.frameLength > 0 {
        wav.add(p)
        heard = true
        left = 30
      } else {
        left = heard ? 2 : 12
      }
      tick()
    }
  }

  /// 一下一下地数，不定一个长闹钟：切出去被系统停住再回来时，长闹钟会马上响，只读了一半也当成读完了
  private func tick() {
    ending?.cancel()
    let w = DispatchWorkItem { [weak self] in
      guard let self = self, !self.over else { return }
      self.left -= 1
      if self.left > 0 { return self.tick() }
      self.over = true
      self.done.signal()
    }
    ending = w
    io.asyncAfter(deadline: .now() + 0.4, execute: w)
  }

  func stop() {
    io.sync {
      over = true
      ending?.cancel()
    }
  }
}

/// 单声道 16 位的 WAV
private final class WavFile {
  private let h: FileHandle
  private var rate: UInt32 = 0
  private var bytes: UInt32 = 0
  private var bad = false

  init?(_ path: String) {
    let fm = FileManager.default
    let dir = (path as NSString).deletingLastPathComponent
    try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    // 前 44 个字节是文件头，读完才知道多长，先空着
    guard fm.createFile(atPath: path, contents: Data(count: 44)),
      let f = FileHandle(forWritingAtPath: path)
    else { return nil }
    h = f
    _ = try? f.seekToEnd()
  }

  func add(_ p: AVAudioPCMBuffer) {
    let n = Int(p.frameLength)
    let step = p.stride
    let hz = UInt32(p.format.sampleRate)
    if rate == 0 { rate = hz }
    if hz == 0 || hz != rate { bad = true }
    if bad { return }
    var out = [Int16](repeating: 0, count: n)
    if let c = p.floatChannelData {
      for i in 0..<n {
        let v = c[0][i * step]
        out[i] = v.isFinite ? Int16(max(-1, min(1, v)) * 32767) : 0
      }
    } else if let c = p.int16ChannelData {
      for i in 0..<n { out[i] = c[0][i * step] }
    } else if let c = p.int32ChannelData {
      for i in 0..<n { out[i] = Int16(truncatingIfNeeded: c[0][i * step] >> 16) }
    } else {
      bad = true
      return
    }
    let d = out.withUnsafeBytes { Data($0) }
    do {
      try h.write(contentsOf: d)
      bytes += UInt32(d.count)
    } catch {
      bad = true  // 多半是空间满了
    }
  }

  /// 补上文件头。没读出声音、没写完都算失败
  func close() -> Bool {
    defer { try? h.close() }
    if bad || bytes == 0 { return false }
    var d = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    d.append(contentsOf: Array("RIFF".utf8))
    u32(36 + bytes)
    d.append(contentsOf: Array("WAVEfmt ".utf8))
    u32(16)
    u16(1)  // 没压缩
    u16(1)  // 单声道
    u32(rate)
    u32(rate * 2)
    u16(2)
    u16(16)
    d.append(contentsOf: Array("data".utf8))
    u32(bytes)
    do {
      try h.seek(toOffset: 0)
      try h.write(contentsOf: d)
      return true
    } catch {
      return false
    }
  }
}
