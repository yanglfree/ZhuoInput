import Foundation

/// Retains strong symbol references to all `zhuo_ffi.h` C functions so `DynamicLibrary.process()`
/// resolves every entry point even when dead-code stripping is enabled.
@inline(never)
func zhuoKeepFfiSymbolsAlive() -> Int {
  let pointers: [UnsafeRawPointer?] = [
    unsafeBitCast(zhuo_engine_new as (@convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> OpaquePointer?), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_free as (@convention(c) (OpaquePointer?) -> Void), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_get_config_json as (@convention(c) (OpaquePointer?) -> UnsafeMutablePointer<CChar>?), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_set_config_json as (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_reload_custom_phrases as (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_import_file as (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UInt64) -> UnsafeMutablePointer<CChar>?), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_get_stats_json as (@convention(c) (OpaquePointer?) -> UnsafeMutablePointer<CChar>?), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_export_user_tsv as (@convention(c) (OpaquePointer?) -> UnsafeMutablePointer<CChar>?), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_reset_user_dict as (@convention(c) (OpaquePointer?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_flush_user_dict as (@convention(c) (OpaquePointer?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_flush_wal as (@convention(c) (OpaquePointer?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_string_free as (@convention(c) (UnsafeMutablePointer<CChar>?) -> Void), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_new as (@convention(c) (OpaquePointer?) -> OpaquePointer?), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_free as (@convention(c) (OpaquePointer?) -> Void), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_process_key as (@convention(c) (OpaquePointer?, UnsafePointer<ZhuoKeyEvent>?, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_activate as (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_deactivate as (@convention(c) (OpaquePointer?) -> UnsafeMutablePointer<CChar>?), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_reset as (@convention(c) (OpaquePointer?) -> Void), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_select_candidate as (@convention(c) (OpaquePointer?, UInt32, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_step_page as (@convention(c) (OpaquePointer?, Bool, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_toggle_input_mode as (@convention(c) (OpaquePointer?, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_toggle_charset as (@convention(c) (OpaquePointer?, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_toggle_punctuation as (@convention(c) (OpaquePointer?, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_set_t9 as (@convention(c) (OpaquePointer?, Bool) -> Void), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_total_candidates as (@convention(c) (OpaquePointer?) -> UInt32), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_peek_candidates as (@convention(c) (OpaquePointer?, UInt32, UInt32, UnsafeMutablePointer<UInt32>?) -> UnsafePointer<ZhuoCandidateC>?), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_select_candidate_at as (@convention(c) (OpaquePointer?, UInt32, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_suppress_candidate_at as (@convention(c) (OpaquePointer?, UInt32, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_move_caret as (@convention(c) (OpaquePointer?, Int32, Bool, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_get_t9_syllables_json as (@convention(c) (OpaquePointer?) -> UnsafeMutablePointer<CChar>?), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_peek_t9_syllables as (@convention(c) (OpaquePointer?, UnsafeMutablePointer<UInt32>?) -> UnsafePointer<UnsafePointer<CChar>?>?), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_filter_t9_syllable as (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_load_handwriting_model as (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_engine_has_handwriting_model as (@convention(c) (OpaquePointer?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_recognize_handwriting as (@convention(c) (OpaquePointer?, UnsafePointer<Float>?, UnsafePointer<UInt32>?, UInt32, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_commit_handwriting_candidate as (@convention(c) (OpaquePointer?, UInt32, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
    unsafeBitCast(zhuo_session_predict_next as (@convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafeMutablePointer<ZhuoKeyResult>?) -> Bool), to: UnsafeRawPointer?.self),
  ]
  return pointers.compactMap { $0 }.count
}
