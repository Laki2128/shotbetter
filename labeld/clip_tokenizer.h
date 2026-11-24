/*
 * CLIP byte-level BPE tokenizer for shotbetter-labeld.
 *
 * This mirrors the tokenizer used by OpenAI CLIP and compatible models:
 * whitespace cleanup, lowercasing, the CLIP pre-tokenisation pattern, the
 * GPT-2 byte encoder, byte-level BPE from vocab.json/merges.txt, and the
 * start/end/pad handling for a fixed context length.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

#ifndef SHOTBETTER_CLIP_TOKENIZER_H
#define SHOTBETTER_CLIP_TOKENIZER_H

#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

class ClipTokenizer {
public:
    ClipTokenizer();

    bool load(const std::string &vocab_path, const std::string &merges_path,
        int context_length, std::string *error);

    std::vector<int64_t> encode(const std::string &text) const;
    std::vector<int64_t> encode_unpadded(const std::string &text) const;
    std::string decode(const std::vector<int64_t> &ids) const;

    int context_length() const { return context_length_; }
    int end_token() const { return end_id_; }

private:
    std::string clean_and_lowercase(const std::string &text) const;
    std::vector<std::string> pre_tokenize(const std::string &text) const;
    std::vector<std::string> bpe(const std::string &token) const;
    std::string byte_encode(const std::string &utf8) const;
    std::vector<std::string> split_codepoints(const std::string &text) const;

    int context_length_ = 77;
    int start_id_ = -1;
    int end_id_ = -1;
    int pad_id_ = 0;
    std::unordered_map<std::string, int> encoder_;
    std::unordered_map<std::string, int> merge_ranks_;
    std::vector<std::string> byte_encoder_;
    mutable std::unordered_map<std::string, std::vector<std::string>> cache_;
};

#endif // SHOTBETTER_CLIP_TOKENIZER_H
