#include "ZhuoBrokerProtocol.h"

#include <cstring>

namespace zhuo::win {

namespace {

class ByteWriter {
public:
    void WriteU8(uint8_t v) { buf_.push_back(v); }
    void WriteBool(bool v) { buf_.push_back(v ? 1u : 0u); }

    void WriteU16(uint16_t v) {
        buf_.push_back(static_cast<uint8_t>(v & 0xFFu));
        buf_.push_back(static_cast<uint8_t>((v >> 8) & 0xFFu));
    }

    void WriteI16(int16_t v) { WriteU16(static_cast<uint16_t>(v)); }

    void WriteU32(uint32_t v) {
        buf_.push_back(static_cast<uint8_t>(v & 0xFFu));
        buf_.push_back(static_cast<uint8_t>((v >> 8) & 0xFFu));
        buf_.push_back(static_cast<uint8_t>((v >> 16) & 0xFFu));
        buf_.push_back(static_cast<uint8_t>((v >> 24) & 0xFFu));
    }

    void WriteI32(int32_t v) { WriteU32(static_cast<uint32_t>(v)); }

    void WriteU64(uint64_t v) {
        for (int i = 0; i < 8; ++i) {
            buf_.push_back(static_cast<uint8_t>((v >> (i * 8)) & 0xFFu));
        }
    }

    void WriteString(const std::string& s) {
        const uint32_t len = static_cast<uint32_t>(s.size());
        WriteU32(len);
        if (len > 0) {
            const size_t pos = buf_.size();
            buf_.resize(pos + len);
            std::memcpy(buf_.data() + pos, s.data(), len);
        }
    }

    void WriteCaretRect(const CaretRectDto& r) {
        WriteI32(r.left);
        WriteI32(r.top);
        WriteI32(r.right);
        WriteI32(r.bottom);
        WriteBool(r.valid);
    }

    void WriteKeyResult(const KeyResultPayload& k) {
        WriteBool(k.consumed);
        WriteBool(k.has_commit);
        WriteString(k.commit_text);
        WriteString(k.preedit_text);
        WriteU32(k.preedit_caret_utf16);
        WriteU32(static_cast<uint32_t>(k.candidates.size()));
        for (const auto& c : k.candidates) {
            WriteString(c.text);
            WriteString(c.comment);
        }
        WriteU32(k.highlighted_index);
        WriteU32(k.page_index);
        WriteU32(k.total_pages);
        WriteBool(k.has_prev_page);
        WriteBool(k.has_next_page);
        WriteU8(k.input_mode);
        WriteU8(k.punctuation_mode);
        WriteU8(k.charset_mode);
        WriteBool(k.has_hud_badge);
        WriteString(k.hud_badge);
    }

    std::vector<uint8_t> Finish(BrokerMessageType msg_type, uint32_t seq) {
        if (buf_.size() > ZHUO_MAX_IPC_PAYLOAD) {
            return {};
        }
        FrameHeader hdr{};
        hdr.magic = ZHUO_BROKER_MAGIC;
        hdr.version = ZHUO_BROKER_PROTOCOL_VERSION;
        hdr.msg_type = static_cast<uint16_t>(msg_type);
        hdr.payload_len = static_cast<uint32_t>(buf_.size());
        hdr.request_seq = seq;

        std::vector<uint8_t> frame(sizeof(FrameHeader) + buf_.size());
        std::memcpy(frame.data(), &hdr, sizeof(FrameHeader));
        if (!buf_.empty()) {
            std::memcpy(frame.data() + sizeof(FrameHeader), buf_.data(), buf_.size());
        }
        return frame;
    }

private:
    std::vector<uint8_t> buf_;
};

class ByteReader {
public:
    ByteReader(const uint8_t* ptr, size_t len) : ptr_(ptr), len_(len) {}

    bool ReadU8(uint8_t& out) {
        if (pos_ + 1 > len_) return false;
        out = ptr_[pos_++];
        return true;
    }

    bool ReadBool(bool& out) {
        uint8_t v = 0;
        if (!ReadU8(v)) return false;
        out = (v != 0);
        return true;
    }

    bool ReadU16(uint16_t& out) {
        if (pos_ + 2 > len_) return false;
        out = static_cast<uint16_t>(ptr_[pos_]) | (static_cast<uint16_t>(ptr_[pos_ + 1]) << 8);
        pos_ += 2;
        return true;
    }

    bool ReadI16(int16_t& out) {
        uint16_t u = 0;
        if (!ReadU16(u)) return false;
        out = static_cast<int16_t>(u);
        return true;
    }

    bool ReadU32(uint32_t& out) {
        if (pos_ + 4 > len_) return false;
        out = static_cast<uint32_t>(ptr_[pos_])
            | (static_cast<uint32_t>(ptr_[pos_ + 1]) << 8)
            | (static_cast<uint32_t>(ptr_[pos_ + 2]) << 16)
            | (static_cast<uint32_t>(ptr_[pos_ + 3]) << 24);
        pos_ += 4;
        return true;
    }

    bool ReadI32(int32_t& out) {
        uint32_t u = 0;
        if (!ReadU32(u)) return false;
        out = static_cast<int32_t>(u);
        return true;
    }

    bool ReadU64(uint64_t& out) {
        if (pos_ + 8 > len_) return false;
        uint64_t val = 0;
        for (int i = 0; i < 8; ++i) {
            val |= static_cast<uint64_t>(ptr_[pos_ + i]) << (i * 8);
        }
        pos_ += 8;
        out = val;
        return true;
    }

    bool ReadString(std::string& out) {
        uint32_t slen = 0;
        if (!ReadU32(slen)) return false;
        if (slen > len_ - pos_ || slen > ZHUO_MAX_IPC_PAYLOAD) return false;
        out.assign(reinterpret_cast<const char*>(ptr_ + pos_), slen);
        pos_ += slen;
        return true;
    }

    bool ReadCaretRect(CaretRectDto& out) {
        return ReadI32(out.left) && ReadI32(out.top) && ReadI32(out.right) && ReadI32(out.bottom) && ReadBool(out.valid);
    }

    bool ReadKeyResult(KeyResultPayload& out) {
        uint32_t count = 0;
        if (!ReadBool(out.consumed) || !ReadBool(out.has_commit) || !ReadString(out.commit_text)
            || !ReadString(out.preedit_text) || !ReadU32(out.preedit_caret_utf16) || !ReadU32(count)) {
            return false;
        }
        if (count > 256) return false;
        out.candidates.clear();
        out.candidates.reserve(count);
        for (uint32_t i = 0; i < count; ++i) {
            CandidateDto c;
            if (!ReadString(c.text) || !ReadString(c.comment)) return false;
            out.candidates.push_back(std::move(c));
        }
        return ReadU32(out.highlighted_index) && ReadU32(out.page_index) && ReadU32(out.total_pages)
            && ReadBool(out.has_prev_page) && ReadBool(out.has_next_page)
            && ReadU8(out.input_mode) && ReadU8(out.punctuation_mode) && ReadU8(out.charset_mode)
            && ReadBool(out.has_hud_badge) && ReadString(out.hud_badge);
    }

private:
    const uint8_t* ptr_;
    size_t len_;
    size_t pos_ = 0;
};

bool ValidatePayload(const uint8_t* data, size_t len, BrokerMessageType expected_type, FrameHeader& hdr, ByteReader& reader) {
    if (!PeekFrameHeader(data, len, hdr)) return false;
    if (hdr.msg_type != static_cast<uint16_t>(expected_type)) return false;
    if (sizeof(FrameHeader) + hdr.payload_len > len) return false;
    reader = ByteReader(data + sizeof(FrameHeader), hdr.payload_len);
    return true;
}

} // namespace

bool PeekFrameHeader(const uint8_t* data, size_t len, FrameHeader& out_header) {
    if (!data || len < sizeof(FrameHeader)) return false;
    std::memcpy(&out_header, data, sizeof(FrameHeader));
    if (out_header.magic != ZHUO_BROKER_MAGIC) return false;
    if (out_header.version != ZHUO_BROKER_PROTOCOL_VERSION) return false;
    if (out_header.payload_len > ZHUO_MAX_IPC_PAYLOAD) return false;
    return true;
}

std::vector<uint8_t> EncodeOpenSessionRequest(const OpenSessionRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU32(req.client_pid);
    w.WriteU64(req.callback_hwnd);
    w.WriteString(req.app_id);
    return w.Finish(BrokerMessageType::OpenSession, seq);
}

bool DecodeOpenSessionRequest(const uint8_t* data, size_t len, OpenSessionRequest& out, uint32_t* out_seq) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::OpenSession, hdr, r)) return false;
    if (out_seq) *out_seq = hdr.request_seq;
    return r.ReadU32(out.client_pid) && r.ReadU64(out.callback_hwnd) && r.ReadString(out.app_id);
}

std::vector<uint8_t> EncodeOpenSessionReply(const OpenSessionReply& rep, uint32_t seq) {
    ByteWriter w;
    w.WriteU64(rep.session_id);
    w.WriteU8(rep.input_mode);
    w.WriteU8(rep.punctuation_mode);
    w.WriteU8(rep.charset_mode);
    return w.Finish(BrokerMessageType::OpenSession, seq);
}

bool DecodeOpenSessionReply(const uint8_t* data, size_t len, OpenSessionReply& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::OpenSession, hdr, r)) return false;
    return r.ReadU64(out.session_id) && r.ReadU8(out.input_mode) && r.ReadU8(out.punctuation_mode) && r.ReadU8(out.charset_mode);
}

std::vector<uint8_t> EncodeActivateSessionRequest(const ActivateSessionRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU64(req.session_id);
    w.WriteCaretRect(req.caret_rect);
    w.WriteString(req.app_id);
    return w.Finish(BrokerMessageType::ActivateSession, seq);
}

bool DecodeActivateSessionRequest(const uint8_t* data, size_t len, ActivateSessionRequest& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::ActivateSession, hdr, r)) return false;
    return r.ReadU64(out.session_id) && r.ReadCaretRect(out.caret_rect) && r.ReadString(out.app_id);
}

std::vector<uint8_t> EncodeDeactivateSessionRequest(const DeactivateSessionRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU64(req.session_id);
    return w.Finish(BrokerMessageType::DeactivateSession, seq);
}

bool DecodeDeactivateSessionRequest(const uint8_t* data, size_t len, DeactivateSessionRequest& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::DeactivateSession, hdr, r)) return false;
    return r.ReadU64(out.session_id);
}

std::vector<uint8_t> EncodeDeactivateSessionReply(const DeactivateSessionReply& rep, uint32_t seq) {
    ByteWriter w;
    w.WriteBool(rep.has_flushed);
    w.WriteString(rep.flushed_text);
    return w.Finish(BrokerMessageType::DeactivateSession, seq);
}

bool DecodeDeactivateSessionReply(const uint8_t* data, size_t len, DeactivateSessionReply& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::DeactivateSession, hdr, r)) return false;
    return r.ReadBool(out.has_flushed) && r.ReadString(out.flushed_text);
}

std::vector<uint8_t> EncodeCloseSessionRequest(const CloseSessionRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU64(req.session_id);
    return w.Finish(BrokerMessageType::CloseSession, seq);
}

bool DecodeCloseSessionRequest(const uint8_t* data, size_t len, CloseSessionRequest& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::CloseSession, hdr, r)) return false;
    return r.ReadU64(out.session_id);
}

std::vector<uint8_t> EncodeProcessKeyRequest(const ProcessKeyRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU64(req.session_id);
    w.WriteU8(req.kind);
    w.WriteU32(req.vk_code);
    w.WriteU32(req.unicode);
    w.WriteU32(req.modifiers);
    w.WriteU64(req.timestamp_ms);
    w.WriteI16(req.tz_offset_minutes);
    w.WriteCaretRect(req.caret_rect);
    return w.Finish(BrokerMessageType::ProcessKey, seq);
}

bool DecodeProcessKeyRequest(const uint8_t* data, size_t len, ProcessKeyRequest& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::ProcessKey, hdr, r)) return false;
    return r.ReadU64(out.session_id) && r.ReadU8(out.kind) && r.ReadU32(out.vk_code)
        && r.ReadU32(out.unicode) && r.ReadU32(out.modifiers) && r.ReadU64(out.timestamp_ms)
        && r.ReadI16(out.tz_offset_minutes) && r.ReadCaretRect(out.caret_rect);
}

std::vector<uint8_t> EncodeSelectCandidateRequest(const SelectCandidateRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU64(req.session_id);
    w.WriteU32(req.index_in_page);
    return w.Finish(BrokerMessageType::SelectCandidate, seq);
}

bool DecodeSelectCandidateRequest(const uint8_t* data, size_t len, SelectCandidateRequest& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::SelectCandidate, hdr, r)) return false;
    return r.ReadU64(out.session_id) && r.ReadU32(out.index_in_page);
}

std::vector<uint8_t> EncodeStepPageRequest(const StepPageRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU64(req.session_id);
    w.WriteBool(req.forward);
    return w.Finish(BrokerMessageType::StepPage, seq);
}

bool DecodeStepPageRequest(const uint8_t* data, size_t len, StepPageRequest& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::StepPage, hdr, r)) return false;
    return r.ReadU64(out.session_id) && r.ReadBool(out.forward);
}

std::vector<uint8_t> EncodeUpdateCaretRectRequest(const UpdateCaretRectRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU64(req.session_id);
    w.WriteCaretRect(req.caret_rect);
    return w.Finish(BrokerMessageType::UpdateCaretRect, seq);
}

bool DecodeUpdateCaretRectRequest(const uint8_t* data, size_t len, UpdateCaretRectRequest& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::UpdateCaretRect, hdr, r)) return false;
    return r.ReadU64(out.session_id) && r.ReadCaretRect(out.caret_rect);
}

std::vector<uint8_t> EncodePullPendingRequest(const PullPendingRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU64(req.session_id);
    return w.Finish(BrokerMessageType::PullPendingResult, seq);
}

bool DecodePullPendingRequest(const uint8_t* data, size_t len, PullPendingRequest& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::PullPendingResult, hdr, r)) return false;
    return r.ReadU64(out.session_id);
}

std::vector<uint8_t> EncodePullPendingReply(const PullPendingReply& rep, uint32_t seq) {
    ByteWriter w;
    w.WriteBool(rep.has_result);
    if (rep.has_result) {
        w.WriteKeyResult(rep.result);
    }
    return w.Finish(BrokerMessageType::PullPendingResult, seq);
}

bool DecodePullPendingReply(const uint8_t* data, size_t len, PullPendingReply& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::PullPendingResult, hdr, r)) return false;
    if (!r.ReadBool(out.has_result)) return false;
    if (out.has_result) {
        return r.ReadKeyResult(out.result);
    }
    out.result = KeyResultPayload{};
    return true;
}

std::vector<uint8_t> EncodeToggleModeRequest(const ToggleModeRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU64(req.session_id);
    w.WriteU8(static_cast<uint8_t>(req.toggle_kind));
    return w.Finish(BrokerMessageType::ToggleModeCommand, seq);
}

bool DecodeToggleModeRequest(const uint8_t* data, size_t len, ToggleModeRequest& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::ToggleModeCommand, hdr, r)) return false;
    uint8_t k = 0;
    if (!r.ReadU64(out.session_id) || !r.ReadU8(k)) return false;
    out.toggle_kind = static_cast<ToggleCommandKind>(k);
    return true;
}

std::vector<uint8_t> EncodeControlCommandRequest(const ControlCommandRequest& req, uint32_t seq) {
    ByteWriter w;
    w.WriteU8(static_cast<uint8_t>(req.cmd));
    w.WriteString(req.arg_path);
    return w.Finish(BrokerMessageType::ControlCommand, seq);
}

bool DecodeControlCommandRequest(const uint8_t* data, size_t len, ControlCommandRequest& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::ControlCommand, hdr, r)) return false;
    uint8_t c = 0;
    if (!r.ReadU8(c) || !r.ReadString(out.arg_path)) return false;
    out.cmd = static_cast<BrokerControlKind>(c);
    return true;
}

std::vector<uint8_t> EncodeControlCommandReply(const ControlCommandReply& rep, uint32_t seq) {
    ByteWriter w;
    w.WriteBool(rep.ok);
    w.WriteString(rep.message);
    return w.Finish(BrokerMessageType::ControlCommand, seq);
}

bool DecodeControlCommandReply(const uint8_t* data, size_t len, ControlCommandReply& out) {
    FrameHeader hdr{};
    ByteReader r(nullptr, 0);
    if (!ValidatePayload(data, len, BrokerMessageType::ControlCommand, hdr, r)) return false;
    return r.ReadBool(out.ok) && r.ReadString(out.message);
}

std::vector<uint8_t> EncodeKeyResultReply(BrokerMessageType msg_type, const KeyResultPayload& res, uint32_t seq) {
    ByteWriter w;
    w.WriteKeyResult(res);
    return w.Finish(msg_type, seq);
}

bool DecodeKeyResultReply(const uint8_t* data, size_t len, KeyResultPayload& out) {
    FrameHeader hdr{};
    if (!PeekFrameHeader(data, len, hdr)) return false;
    if (sizeof(FrameHeader) + hdr.payload_len > len) return false;
    ByteReader r(data + sizeof(FrameHeader), hdr.payload_len);
    return r.ReadKeyResult(out);
}

std::vector<uint8_t> EncodeAckReply(BrokerMessageType msg_type, bool ok, uint32_t seq) {
    ByteWriter w;
    w.WriteBool(ok);
    return w.Finish(msg_type, seq);
}

bool DecodeAckReply(const uint8_t* data, size_t len, AckReply& out) {
    FrameHeader hdr{};
    if (!PeekFrameHeader(data, len, hdr)) return false;
    if (sizeof(FrameHeader) + hdr.payload_len > len) return false;
    ByteReader r(data + sizeof(FrameHeader), hdr.payload_len);
    return r.ReadBool(out.ok);
}

std::u16string Utf8ToUtf16(const std::string& utf8) {
    std::u16string out;
    out.reserve(utf8.size());
    const size_t n = utf8.size();
    size_t i = 0;
    while (i < n) {
        const uint8_t b0 = static_cast<uint8_t>(utf8[i]);
        uint32_t cp = 0xFFFD;
        if (b0 < 0x80) {
            cp = b0;
            i += 1;
        } else if ((b0 & 0xE0) == 0xC0 && i + 1 < n) {
            const uint8_t b1 = static_cast<uint8_t>(utf8[i + 1]);
            if ((b1 & 0xC0) == 0x80) {
                cp = ((b0 & 0x1Fu) << 6) | (b1 & 0x3Fu);
                if (cp < 0x80) cp = 0xFFFD;
                i += 2;
            } else {
                i += 1;
            }
        } else if ((b0 & 0xF0) == 0xE0 && i + 2 < n) {
            const uint8_t b1 = static_cast<uint8_t>(utf8[i + 1]);
            const uint8_t b2 = static_cast<uint8_t>(utf8[i + 2]);
            if ((b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80) {
                cp = ((b0 & 0x0Fu) << 12) | ((b1 & 0x3Fu) << 6) | (b2 & 0x3Fu);
                if (cp < 0x800 || (cp >= 0xD800 && cp <= 0xDFFF)) cp = 0xFFFD;
                i += 3;
            } else {
                i += 1;
            }
        } else if ((b0 & 0xF8) == 0xF0 && i + 3 < n) {
            const uint8_t b1 = static_cast<uint8_t>(utf8[i + 1]);
            const uint8_t b2 = static_cast<uint8_t>(utf8[i + 2]);
            const uint8_t b3 = static_cast<uint8_t>(utf8[i + 3]);
            if ((b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80) {
                cp = ((b0 & 0x07u) << 18) | ((b1 & 0x3Fu) << 12) | ((b2 & 0x3Fu) << 6) | (b3 & 0x3Fu);
                if (cp < 0x10000 || cp > 0x10FFFF) cp = 0xFFFD;
                i += 4;
            } else {
                i += 1;
            }
        } else {
            i += 1;
        }

        if (cp <= 0xFFFF) {
            out.push_back(static_cast<char16_t>(cp));
        } else {
            cp -= 0x10000;
            out.push_back(static_cast<char16_t>(0xD800 + (cp >> 10)));
            out.push_back(static_cast<char16_t>(0xDC00 + (cp & 0x3FF)));
        }
    }
    return out;
}

std::string Utf16ToUtf8(const std::u16string& utf16) {
    std::string out;
    out.reserve(utf16.size() * 2);
    const size_t n = utf16.size();
    size_t i = 0;
    while (i < n) {
        uint32_t cp = static_cast<uint16_t>(utf16[i]);
        i += 1;
        if (cp >= 0xD800 && cp <= 0xDBFF) {
            if (i < n) {
                const uint32_t low = static_cast<uint16_t>(utf16[i]);
                if (low >= 0xDC00 && low <= 0xDFFF) {
                    cp = 0x10000 + (((cp - 0xD800) << 10) | (low - 0xDC00));
                    i += 1;
                } else {
                    cp = 0xFFFD;
                }
            } else {
                cp = 0xFFFD;
            }
        } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
            cp = 0xFFFD;
        }

        if (cp < 0x80) {
            out.push_back(static_cast<char>(cp));
        } else if (cp < 0x800) {
            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp < 0x10000) {
            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else {
            out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
    }
    return out;
}

} // namespace zhuo::win
