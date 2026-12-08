import Darwin
import Flutter
import UIKit
import XCTest
@testable import Runner

private struct FfiBindings {
  typealias EngineNewFn = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> OpaquePointer?
  typealias EngineFreeFn = @convention(c) (OpaquePointer?) -> Void
  typealias EngineFlushWalFn = @convention(c) (OpaquePointer?) -> Bool
  typealias EngineLoadHwFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?) -> Bool
  typealias SessionNewFn = @convention(c) (OpaquePointer?) -> OpaquePointer?
  typealias SessionFreeFn = @convention(c) (OpaquePointer?) -> Void
  typealias SessionResetFn = @convention(c) (OpaquePointer?) -> Void
  typealias SessionSetT9Fn = @convention(c) (OpaquePointer?, Bool) -> Void
  typealias SessionProcessKeyFn = @convention(c) (
    OpaquePointer?,
    UnsafeRawPointer?,
    UnsafeMutableRawPointer?
  ) -> Bool
  typealias SessionPeekCandidatesFn = @convention(c) (
    OpaquePointer?,
    UInt32,
    UInt32,
    UnsafeMutablePointer<UInt32>?
  ) -> UnsafeRawPointer?
  typealias SessionPeekT9SyllablesFn = @convention(c) (
    OpaquePointer?,
    UnsafeMutablePointer<UInt32>?
  ) -> UnsafePointer<UnsafePointer<CChar>?>?

  let engineNew: EngineNewFn
  let engineFree: EngineFreeFn
  let engineFlushWal: EngineFlushWalFn?
  let engineLoadHw: EngineLoadHwFn?
  let sessionNew: SessionNewFn
  let sessionFree: SessionFreeFn
  let sessionReset: SessionResetFn
  let sessionSetT9: SessionSetT9Fn
  let sessionProcessKey: SessionProcessKeyFn
  let sessionPeekCandidates: SessionPeekCandidatesFn
  let sessionPeekT9Syllables: SessionPeekT9SyllablesFn?

  static func resolve() -> FfiBindings? {
    guard let handle = dlopen(nil, RTLD_NOW) else { return nil }
    func sym<T>(_ name: String) -> T? {
      guard let ptr = dlsym(handle, name) else { return nil }
      return unsafeBitCast(ptr, to: T.self)
    }
    guard
      let engineNew: EngineNewFn = sym("zhuo_engine_new"),
      let engineFree: EngineFreeFn = sym("zhuo_engine_free"),
      let sessionNew: SessionNewFn = sym("zhuo_session_new"),
      let sessionFree: SessionFreeFn = sym("zhuo_session_free"),
      let sessionReset: SessionResetFn = sym("zhuo_session_reset"),
      let sessionSetT9: SessionSetT9Fn = sym("zhuo_session_set_t9"),
      let sessionProcessKey: SessionProcessKeyFn = sym("zhuo_session_process_key"),
      let sessionPeekCandidates: SessionPeekCandidatesFn = sym("zhuo_session_peek_candidates")
    else {
      return nil
    }
    return FfiBindings(
      engineNew: engineNew,
      engineFree: engineFree,
      engineFlushWal: sym("zhuo_engine_flush_wal"),
      engineLoadHw: sym("zhuo_engine_load_handwriting_model"),
      sessionNew: sessionNew,
      sessionFree: sessionFree,
      sessionReset: sessionReset,
      sessionSetT9: sessionSetT9,
      sessionProcessKey: sessionProcessKey,
      sessionPeekCandidates: sessionPeekCandidates,
      sessionPeekT9Syllables: sym("zhuo_session_peek_t9_syllables")
    )
  }
}

final class RunnerTests: XCTestCase {

  private func resolveTestDictURL() -> URL? {
    if let sys = ZhuoSharedPaths.bundleAssetDictURL(named: "system") {
      return sys
    }
    if let seed = ZhuoSharedPaths.bundleAssetDictURL(named: "seed") {
      return seed
    }
    return nil
  }

  private func makeTempUserDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("zhuo_tests_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func sendUnicode(_ ch: UnicodeScalar, ffi: FfiBindings, session: OpaquePointer) -> (consumed: Bool, preedit: String, candidateCount: UInt32) {
    let eventBuf = UnsafeMutableRawPointer.allocate(byteCount: 32, alignment: 8)
    let resultBuf = UnsafeMutableRawPointer.allocate(byteCount: 128, alignment: 8)
    defer {
      eventBuf.deallocate()
      resultBuf.deallocate()
    }
    eventBuf.initializeMemory(as: UInt8.self, repeating: 0, count: 32)
    resultBuf.initializeMemory(as: UInt8.self, repeating: 0, count: 128)

    // ZhuoKeyEvent layout on 64-bit: platform(0), kind(1), unicode(8), timestamp_ms(16), tz(24)
    eventBuf.storeBytes(of: UInt8(3), toByteOffset: 0, as: UInt8.self)
    eventBuf.storeBytes(of: UInt8(0), toByteOffset: 1, as: UInt8.self)
    eventBuf.storeBytes(of: ch.value, toByteOffset: 8, as: UInt32.self)
    eventBuf.storeBytes(of: UInt64(1_700_000_000_000), toByteOffset: 16, as: UInt64.self)
    eventBuf.storeBytes(of: Int16(480), toByteOffset: 24, as: Int16.self)

    let ok = ffi.sessionProcessKey(session, eventBuf, resultBuf)
    guard ok else { return (false, "", 0) }

    let consumed = resultBuf.load(fromByteOffset: 0, as: UInt8.self) != 0
    let preeditPtr = resultBuf.load(fromByteOffset: 16, as: UnsafePointer<CChar>?.self)
    let preedit = preeditPtr.map { String(cString: $0) } ?? ""
    let candCount = resultBuf.load(fromByteOffset: 40, as: UInt32.self)
    return (consumed, preedit, candCount)
  }

  func testSharedPathsCaching() {
    let dir1 = ZhuoSharedPaths.sharedUserDir()
    let dir2 = ZhuoSharedPaths.sharedUserDir()
    XCTAssertEqual(dir1, dir2)
    XCTAssertEqual(ZhuoSharedPaths.sharedSystemDictURL(), dir1.appendingPathComponent("system.zdict"))
    XCTAssertEqual(ZhuoSharedPaths.sharedSeedDictURL(), dir1.appendingPathComponent("seed.zdict"))
    XCTAssertEqual(ZhuoSharedPaths.sharedHandwritingModelURL(), dir1.appendingPathComponent("handwriting.zhand"))
  }

  func testFfiEngineSmokeAndNewSymbols() throws {
    guard let ffi = FfiBindings.resolve() else {
      throw XCTSkip("ZhuoFFI symbols not exported in test host")
    }
    guard let dictURL = resolveTestDictURL() else {
      throw XCTSkip("No bundled .zdict asset available in Runner test host")
    }
    let userDir = try makeTempUserDir()
    defer { try? FileManager.default.removeItem(at: userDir) }

    guard let engine = dictURL.path.withCString({ cDict in
      userDir.path.withCString { cDir in
        ffi.engineNew(cDict, cDir)
      }
    }) else {
      XCTFail("zhuo_engine_new returned nil for \(dictURL.path)")
      return
    }
    defer { ffi.engineFree(engine) }

    guard let session = ffi.sessionNew(engine) else {
      XCTFail("zhuo_session_new returned nil")
      return
    }
    defer { ffi.sessionFree(session) }

    for scalar in "nihao".unicodeScalars {
      let res = sendUnicode(scalar, ffi: ffi, session: session)
      XCTAssertTrue(res.consumed)
    }

    var peekCount: UInt32 = 0
    let candPtr = ffi.sessionPeekCandidates(session, 0, 16, &peekCount)
    XCTAssertNotNil(candPtr)
    XCTAssertGreaterThan(peekCount, 0)

    if let flushWal = ffi.engineFlushWal {
      XCTAssertTrue(flushWal(engine))
    }

    // Verify T9 zero-alloc syllable peek
    ffi.sessionReset(session)
    ffi.sessionSetT9(session, true)
    for scalar in "64".unicodeScalars {
      _ = sendUnicode(scalar, ffi: ffi, session: session)
    }
    if let peekT9 = ffi.sessionPeekT9Syllables {
      var sylCount: UInt32 = 0
      let sylPtr = peekT9(session, &sylCount)
      XCTAssertNotNil(sylPtr)
      XCTAssertGreaterThan(sylCount, 0)
      if let sylPtr {
        let first = sylPtr[0].map { String(cString: $0) } ?? ""
        XCTAssertFalse(first.isEmpty)
      }
    }
  }

  func testFfiOpenAndKeystrokeLatency() throws {
    guard let ffi = FfiBindings.resolve() else {
      throw XCTSkip("ZhuoFFI symbols not exported in test host")
    }
    guard let dictURL = resolveTestDictURL() else {
      throw XCTSkip("No bundled .zdict asset available in Runner test host")
    }
    let userDir = try makeTempUserDir()
    defer { try? FileManager.default.removeItem(at: userDir) }

    let openStart = CFAbsoluteTimeGetCurrent()
    guard let engine = dictURL.path.withCString({ cDict in
      userDir.path.withCString { cDir in
        ffi.engineNew(cDict, cDir)
      }
    }) else {
      XCTFail("zhuo_engine_new returned nil")
      return
    }
    let openMs = (CFAbsoluteTimeGetCurrent() - openStart) * 1000.0
    defer { ffi.engineFree(engine) }
    XCTAssertLessThan(openMs, 100.0, "Zero-fault mmap engine open took \(openMs) ms")

    guard let session = ffi.sessionNew(engine) else {
      XCTFail("zhuo_session_new returned nil")
      return
    }
    defer { ffi.sessionFree(session) }

    // Warm up once
    for scalar in "nihao".unicodeScalars {
      _ = sendUnicode(scalar, ffi: ffi, session: session)
    }
    ffi.sessionReset(session)

    let iterations = 20
    let scalars = Array("nihao".unicodeScalars)
    let keyStart = CFAbsoluteTimeGetCurrent()
    for _ in 0..<iterations {
      ffi.sessionReset(session)
      for scalar in scalars {
        let res = sendUnicode(scalar, ffi: ffi, session: session)
        XCTAssertTrue(res.consumed)
        var peekCount: UInt32 = 0
        _ = ffi.sessionPeekCandidates(session, 0, 16, &peekCount)
      }
    }
    let totalKeys = Double(iterations * scalars.count)
    let avgMs = ((CFAbsoluteTimeGetCurrent() - keyStart) * 1000.0) / totalKeys
    XCTAssertLessThan(avgMs, 5.0, "Average keystroke + peek latency was \(avgMs) ms")
  }
}
