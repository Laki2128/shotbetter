/*
 * CLIP byte-level BPE tokenizer for shotbetter-labeld.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

#include "clip_tokenizer.h"
#include "json_lite.h"

#include <algorithm>
#include <cctype>
#include <cstring>
#include <fstream>
#include <sstream>

namespace {

struct Codepoint {
    uint32_t value = 0;
    size_t length = 1;
};

bool decode_utf8(const std::string &text, size_t offset, Codepoint *out) {
    if (offset >= text.size())
        return false;

    unsigned char first = static_cast<unsigned char>(text[offset]);
    if (first < 0x80) {
        out->value = first;
        out->length = 1;
        return true;
    }

    int extra = 0;
    uint32_t value = 0;
    if ((first & 0xE0) == 0xC0) {
        extra = 1;
        value = first & 0x1F;
    } else if ((first & 0xF0) == 0xE0) {
        extra = 2;
        value = first & 0x0F;
    } else if ((first & 0xF8) == 0xF0) {
        extra = 3;
        value = first & 0x07;
    } else {
        out->value = first;
        out->length = 1;
        return true;
    }

    if (offset + extra >= text.size()) {
        out->value = first;
        out->length = 1;
        return true;
    }

    for (int ctr = 1; ctr <= extra; ++ctr) {
        unsigned char next = static_cast<unsigned char>(text[offset + ctr]);
        if ((next & 0xC0) != 0x80) {
            out->value = first;
            out->length = 1;
            return true;
        }
        value = (value << 6) | (next & 0x3F);
    }

    out->value = value;
    out->length = static_cast<size_t>(extra + 1);
    return true;
}

void append_utf8(std::string *out, uint32_t codepoint) {
    if (codepoint <= 0x7F) {
        out->push_back(static_cast<char>(codepoint));
    } else if (codepoint <= 0x7FF) {
        out->push_back(static_cast<char>(0xC0 | (codepoint >> 6)));
        out->push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
    } else if (codepoint <= 0xFFFF) {
        out->push_back(static_cast<char>(0xE0 | (codepoint >> 12)));
        out->push_back(static_cast<char>(0x80 | ((codepoint >> 6) & 0x3F)));
        out->push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
    } else {
        out->push_back(static_cast<char>(0xF0 | (codepoint >> 18)));
        out->push_back(static_cast<char>(0x80 | ((codepoint >> 12) & 0x3F)));
        out->push_back(static_cast<char>(0x80 | ((codepoint >> 6) & 0x3F)));
        out->push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
    }
}

bool is_space(uint32_t codepoint) {
    return codepoint == 0x09 || codepoint == 0x0A || codepoint == 0x0B
        || codepoint == 0x0C || codepoint == 0x0D || codepoint == 0x20
        || codepoint == 0x85 || codepoint == 0xA0 || codepoint == 0x1680
        || (codepoint >= 0x2000 && codepoint <= 0x200A)
        || codepoint == 0x2028 || codepoint == 0x2029 || codepoint == 0x202F
        || codepoint == 0x205F || codepoint == 0x3000;
}

bool is_ascii_digit(uint32_t codepoint) {
    return codepoint >= '0' && codepoint <= '9';
}

bool is_emoji_or_symbol(uint32_t codepoint) {
    return (codepoint >= 0x1F000 && codepoint <= 0x1FAFF)
        || (codepoint >= 0x2600 && codepoint <= 0x27BF)
        || (codepoint >= 0x2190 && codepoint <= 0x21FF)
        || (codepoint >= 0x2300 && codepoint <= 0x23FF)
        || (codepoint >= 0x2B00 && codepoint <= 0x2BFF)
        || codepoint == 0x200D || codepoint == 0xFE0F;
}

bool is_letter(uint32_t codepoint) {
    if (codepoint < 0x80)
        return std::isalpha(static_cast<int>(codepoint)) != 0;

    if (is_emoji_or_symbol(codepoint))
        return false;

    // Treat the remaining non-ASCII codepoints as letters.  This covers Latin
    // accents and the CJK/Hangul/Arabic/etc. ranges commonly typed into a
    // search box; the full CLIP regex uses Unicode properties, which would
    // require an extra locale/Unicode dependency.
    return true;
}

std::string pair_key(const std::string &left, const std::string &right) {
    return left + '\x1f' + right;
}

std::string codepoint_to_string(uint32_t codepoint) {
    std::string out;
    append_utf8(&out, codepoint);
    return out;
}

} // namespace

ClipTokenizer::ClipTokenizer() {
    // GPT-2/CLIP bytes_to_unicode() table.
    std::vector<int> byte_values;
    for (int value = static_cast<int>('!'); value <= static_cast<int>('~'); ++value)
        byte_values.push_back(value);
    for (int value = 0xA1; value <= 0xAC; ++value)
        byte_values.push_back(value);
    for (int value = 0xAE; value <= 0xFF; ++value)
        byte_values.push_back(value);

    std::vector<int> codepoints = byte_values;
    int extra = 0;
    for (int value = 0; value < 256; ++value) {
        if (std::find(byte_values.begin(), byte_values.end(), value) == byte_values.end()) {
            byte_values.push_back(value);
            codepoints.push_back(256 + extra);
            ++extra;
        }
    }

    byte_encoder_.resize(256);
    for (size_t ctr = 0; ctr < byte_values.size(); ++ctr)
        byte_encoder_[static_cast<size_t>(byte_values[ctr])] = codepoint_to_string(
            static_cast<uint32_t>(codepoints[ctr]));
}

bool ClipTokenizer::load(const std::string &vocab_path, const std::string &merges_path,
    int context_length, std::string *error) {
    context_length_ = context_length > 0 ? context_length : 77;
    encoder_.clear();
    merge_ranks_.clear();
    cache_.clear();

    std::ifstream vocab_stream(vocab_path);
    if (!vocab_stream) {
        if (error != nullptr)
            *error = "unable to open vocab file " + vocab_path;
        return false;
    }

    std::stringstream vocab_buffer;
    vocab_buffer << vocab_stream.rdbuf();
    jsonlite::Value vocab;
    std::string parse_error;
    if (!jsonlite::parse(vocab_buffer.str(), &vocab, &parse_error) || !vocab.is_object()) {
        if (error != nullptr)
            *error = "invalid vocab JSON in " + vocab_path + ": " + parse_error;
        return false;
    }

    for (const auto &entry : vocab.object) {
        if (entry.second.type != jsonlite::Type::Number)
            continue;
        encoder_[entry.first] = static_cast<int>(entry.second.number);
    }

    auto start_it = encoder_.find("<|startoftext|>");
    auto end_it = encoder_.find("<|endoftext|>");
    if (start_it == encoder_.end() || end_it == encoder_.end()) {
        if (error != nullptr)
            *error = "vocab is missing CLIP start/end tokens";
        return false;
    }
    start_id_ = start_it->second;
    end_id_ = end_it->second;
    // The reference CLIP tokenizer pads with zero, not with the end token.
    pad_id_ = 0;

    std::ifstream merges_stream(merges_path);
    if (!merges_stream) {
        if (error != nullptr)
            *error = "unable to open merges file " + merges_path;
        return false;
    }

    std::string line;
    int rank = 0;
    while (std::getline(merges_stream, line)) {
        if (!line.empty() && line.back() == '\r')
            line.pop_back();
        if (line.empty() || line[0] == '#')
            continue;

        std::istringstream fields(line);
        std::string left;
        std::string right;
        if (!(fields >> left >> right))
            continue;

        merge_ranks_[pair_key(left, right)] = rank++;
    }

    if (merge_ranks_.empty()) {
        if (error != nullptr)
            *error = "merges file is empty: " + merges_path;
        return false;
    }

    return true;
}

std::string ClipTokenizer::clean_and_lowercase(const std::string &text) const {
    std::string lowered;
    lowered.reserve(text.size());

    size_t offset = 0;
    while (offset < text.size()) {
        Codepoint codepoint;
        if (!decode_utf8(text, offset, &codepoint))
            break;
        offset += codepoint.length;

        if (codepoint.value < 0x80) {
            char value = static_cast<char>(codepoint.value);
            if (value >= 'A' && value <= 'Z')
                value = static_cast<char>(value - 'A' + 'a');
            lowered.push_back(value);
        } else {
            append_utf8(&lowered, codepoint.value);
        }
    }

    std::string cleaned;
    cleaned.reserve(lowered.size());
    bool pending_space = false;
    offset = 0;
    while (offset < lowered.size()) {
        Codepoint codepoint;
        if (!decode_utf8(lowered, offset, &codepoint))
            break;
        offset += codepoint.length;

        if (is_space(codepoint.value)) {
            pending_space = !cleaned.empty();
            continue;
        }

        if (pending_space) {
            cleaned.push_back(' ');
            pending_space = false;
        }

        append_utf8(&cleaned, codepoint.value);
    }

    return cleaned;
}

std::vector<std::string> ClipTokenizer::split_codepoints(const std::string &text) const {
    std::vector<std::string> result;
    size_t offset = 0;
    while (offset < text.size()) {
        Codepoint codepoint;
        if (!decode_utf8(text, offset, &codepoint))
            break;
        result.push_back(text.substr(offset, codepoint.length));
        offset += codepoint.length;
    }

    return result;
}

std::string ClipTokenizer::byte_encode(const std::string &utf8) const {
    std::string result;
    for (unsigned char byte : utf8)
        result += byte_encoder_[byte];

    return result;
}

std::vector<std::string> ClipTokenizer::pre_tokenize(const std::string &text) const {
    std::vector<std::string> tokens;
    size_t offset = 0;

    while (offset < text.size()) {
        // CLIP's explicit special tokens are passed through as single tokens.
        if (text.compare(offset, 15, "<|startoftext|>") == 0) {
            tokens.push_back("<|startoftext|>");
            offset += 15;
            continue;
        }
        if (text.compare(offset, 13, "<|endoftext|>") == 0) {
            tokens.push_back("<|endoftext|>");
            offset += 13;
            continue;
        }

        // English contraction suffixes are separate tokens in CLIP.
        if (text[offset] == '\'') {
            static const char *suffixes[] = { "'s", "'t", "'re", "'ve", "'m", "'ll", "'d" };
            bool matched = false;
            for (const char *suffix : suffixes) {
                size_t length = std::strlen(suffix);
                if (text.compare(offset, length, suffix) == 0) {
                    tokens.push_back(suffix);
                    offset += length;
                    matched = true;
                    break;
                }
            }
            if (matched)
                continue;
        }

        Codepoint codepoint;
        if (!decode_utf8(text, offset, &codepoint))
            break;

        size_t start = offset;
        if (is_letter(codepoint.value)) {
            while (offset < text.size()) {
                Codepoint current;
                if (!decode_utf8(text, offset, &current) || !is_letter(current.value))
                    break;
                offset += current.length;
            }
            tokens.push_back(text.substr(start, offset - start));
        } else if (is_ascii_digit(codepoint.value)) {
            offset += codepoint.length;
            tokens.push_back(text.substr(start, offset - start));
        } else if (is_space(codepoint.value)) {
            offset += codepoint.length;
        } else {
            while (offset < text.size()) {
                Codepoint current;
                if (!decode_utf8(text, offset, &current))
                    break;
                if (is_space(current.value) || is_letter(current.value)
                    || is_ascii_digit(current.value)) {
                    break;
                }
                offset += current.length;
            }
            tokens.push_back(text.substr(start, offset - start));
        }
    }

    return tokens;
}

std::vector<std::string> ClipTokenizer::bpe(const std::string &token) const {
    auto cached = cache_.find(token);
    if (cached != cache_.end())
        return cached->second;

    std::vector<std::string> word = split_codepoints(token);
    if (word.empty())
        return word;

    word.back() += "</w>";

    while (word.size() > 1) {
        int best_rank = -1;
        for (size_t ctr = 0; ctr + 1 < word.size(); ++ctr) {
            auto it = merge_ranks_.find(pair_key(word[ctr], word[ctr + 1]));
            if (it == merge_ranks_.end())
                continue;
            if (best_rank < 0 || it->second < best_rank) {
                best_rank = it->second;
            }
        }

        if (best_rank < 0)
            break;

        std::vector<std::string> merged;
        merged.reserve(word.size());
        for (size_t ctr = 0; ctr < word.size();) {
            if (ctr + 1 < word.size()) {
                auto it = merge_ranks_.find(pair_key(word[ctr], word[ctr + 1]));
                if (it != merge_ranks_.end() && it->second == best_rank) {
                    merged.push_back(word[ctr] + word[ctr + 1]);
                    ctr += 2;
                    continue;
                }
            }
            merged.push_back(word[ctr++]);
        }
        word.swap(merged);
    }

    cache_[token] = word;
    return word;
}

std::vector<int64_t> ClipTokenizer::encode_unpadded(const std::string &text) const {
    std::vector<int64_t> ids;
    ids.push_back(start_id_);

    std::string cleaned = clean_and_lowercase(text);
    for (const std::string &token : pre_tokenize(cleaned)) {
        auto direct = encoder_.find(token);
        if (direct != encoder_.end() && token.size() > 2 && token.front() == '<'
            && token.back() == '>') {
            ids.push_back(direct->second);
            continue;
        }

        std::string encoded = byte_encode(token);
        for (const std::string &piece : bpe(encoded)) {
            auto it = encoder_.find(piece);
            if (it != encoder_.end())
                ids.push_back(it->second);
        }
    }

    ids.push_back(end_id_);
    return ids;
}

std::vector<int64_t> ClipTokenizer::encode(const std::string &text) const {
    std::vector<int64_t> ids = encode_unpadded(text);
    if (static_cast<int>(ids.size()) > context_length_) {
        ids.resize(static_cast<size_t>(context_length_ - 1));
        ids.push_back(end_id_);
    }
    while (static_cast<int>(ids.size()) < context_length_)
        ids.push_back(pad_id_);

    return ids;
}

std::string ClipTokenizer::decode(const std::vector<int64_t> &ids) const {
    std::string encoded;
    for (int64_t id : ids) {
        if (id == start_id_ || id == end_id_)
            continue;
        for (const auto &entry : encoder_) {
            if (entry.second == id) {
                encoded += entry.first;
                break;
            }
        }
    }

    std::string result;
    std::string current;
    for (const std::string &codepoint : split_codepoints(encoded)) {
        if (codepoint.size() >= 4 && codepoint.compare(codepoint.size() - 4, 4, "</w>") == 0) {
            current += codepoint.substr(0, codepoint.size() - 4);
            std::string decoded;
            for (const std::string &piece : split_codepoints(current)) {
                for (size_t byte = 0; byte < byte_encoder_.size(); ++byte) {
                    if (byte_encoder_[byte] == piece) {
                        decoded.push_back(static_cast<char>(byte));
                        break;
                    }
                }
            }
            result += decoded + " ";
            current.clear();
        } else {
            current += codepoint;
        }
    }

    if (!current.empty()) {
        std::string decoded;
        for (const std::string &piece : split_codepoints(current)) {
            for (size_t byte = 0; byte < byte_encoder_.size(); ++byte) {
                if (byte_encoder_[byte] == piece) {
                    decoded.push_back(static_cast<char>(byte));
                    break;
                }
            }
        }
        result += decoded;
    }

    if (!result.empty() && result.back() == ' ')
        result.pop_back();

    return result;
}
