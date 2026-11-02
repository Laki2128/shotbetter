/*
 * Small JSON reader/writer for shotbetter-labeld.
 *
 * The helper deliberately depends only on the C++ standard library, OpenCV
 * and ONNX Runtime.  This parser covers the subset needed for pack.json, the
 * serve protocol and the tokenizer reference test: objects, arrays, strings,
 * numbers, booleans and null.  It is not a general-purpose JSON library.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

#ifndef SHOTBETTER_JSON_LITE_H
#define SHOTBETTER_JSON_LITE_H

#include <map>
#include <sstream>
#include <string>
#include <vector>

namespace jsonlite {

enum class Type {
    Null,
    Bool,
    Number,
    String,
    Array,
    Object
};

struct Value {
    Type type = Type::Null;
    bool boolean = false;
    double number = 0.0;
    std::string string;
    std::vector<Value> array;
    std::map<std::string, Value> object;

    bool is_object() const { return type == Type::Object; }
    bool is_array() const { return type == Type::Array; }
    bool is_string() const { return type == Type::String; }
    bool is_number() const { return type == Type::Number; }

    bool has(const std::string &key) const {
        return type == Type::Object && object.find(key) != object.end();
    }

    const Value *get(const std::string &key) const {
        if (type != Type::Object)
            return nullptr;

        auto it = object.find(key);
        return (it != object.end()) ? &it->second : nullptr;
    }

    std::string string_or(const std::string &key, const std::string &fallback) const {
        const Value *value = get(key);
        return (value != nullptr && value->type == Type::String) ? value->string : fallback;
    }

    double number_or(const std::string &key, double fallback) const {
        const Value *value = get(key);
        return (value != nullptr && value->type == Type::Number) ? value->number : fallback;
    }

    bool bool_or(const std::string &key, bool fallback) const {
        const Value *value = get(key);
        return (value != nullptr && value->type == Type::Bool) ? value->boolean : fallback;
    }
};

class Parser {
public:
    Parser(const std::string &text) : text_(text), pos_(0) {}

    bool parse(Value *out, std::string *error) {
        skip_whitespace();
        if (!parse_value(out, error))
            return false;

        skip_whitespace();
        if (pos_ != text_.size()) {
            if (error != nullptr)
                *error = "trailing characters after JSON value";
            return false;
        }

        return true;
    }

private:
    const std::string &text_;
    size_t pos_;

    void skip_whitespace() {
        while (pos_ < text_.size()) {
            char c = text_[pos_];
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r')
                ++pos_;
            else
                break;
        }
    }

    bool consume(char expected) {
        skip_whitespace();
        if (pos_ >= text_.size() || text_[pos_] != expected)
            return false;

        ++pos_;
        return true;
    }

    bool parse_value(Value *out, std::string *error) {
        skip_whitespace();
        if (pos_ >= text_.size()) {
            if (error != nullptr)
                *error = "unexpected end of JSON";
            return false;
        }

        char c = text_[pos_];
        if (c == '{')
            return parse_object(out, error);
        if (c == '[')
            return parse_array(out, error);
        if (c == '"') {
            out->type = Type::String;
            return parse_string(&out->string, error);
        }
        if (c == 't' || c == 'f')
            return parse_bool(out);
        if (c == 'n')
            return parse_null(out);
        if (c == '-' || (c >= '0' && c <= '9'))
            return parse_number(out, error);

        if (error != nullptr)
            *error = "unexpected character in JSON";
        return false;
    }

    bool parse_object(Value *out, std::string *error) {
        out->type = Type::Object;
        ++pos_; // '{'

        skip_whitespace();
        if (pos_ < text_.size() && text_[pos_] == '}') {
            ++pos_;
            return true;
        }

        while (pos_ < text_.size()) {
            skip_whitespace();
            if (pos_ >= text_.size() || text_[pos_] != '"') {
                if (error != nullptr)
                    *error = "expected object key";
                return false;
            }

            std::string key;
            if (!parse_string(&key, error))
                return false;

            if (!consume(':')) {
                if (error != nullptr)
                    *error = "expected ':' after object key";
                return false;
            }

            Value value;
            if (!parse_value(&value, error))
                return false;
            out->object[key] = value;

            skip_whitespace();
            if (pos_ < text_.size() && text_[pos_] == ',') {
                ++pos_;
                continue;
            }
            if (pos_ < text_.size() && text_[pos_] == '}') {
                ++pos_;
                return true;
            }

            if (error != nullptr)
                *error = "expected ',' or '}' in object";
            return false;
        }

        if (error != nullptr)
            *error = "unterminated object";
        return false;
    }

    bool parse_array(Value *out, std::string *error) {
        out->type = Type::Array;
        ++pos_; // '['

        skip_whitespace();
        if (pos_ < text_.size() && text_[pos_] == ']') {
            ++pos_;
            return true;
        }

        while (pos_ < text_.size()) {
            Value value;
            if (!parse_value(&value, error))
                return false;
            out->array.push_back(value);

            skip_whitespace();
            if (pos_ < text_.size() && text_[pos_] == ',') {
                ++pos_;
                continue;
            }
            if (pos_ < text_.size() && text_[pos_] == ']') {
                ++pos_;
                return true;
            }

            if (error != nullptr)
                *error = "expected ',' or ']' in array";
            return false;
        }

        if (error != nullptr)
            *error = "unterminated array";
        return false;
    }

    static int hex_value(char c) {
        if (c >= '0' && c <= '9')
            return c - '0';
        if (c >= 'a' && c <= 'f')
            return c - 'a' + 10;
        if (c >= 'A' && c <= 'F')
            return c - 'A' + 10;
        return -1;
    }

    static void append_utf8(std::string *out, unsigned int codepoint) {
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

    bool parse_string(std::string *out, std::string *error) {
        if (pos_ >= text_.size() || text_[pos_] != '"')
            return false;

        ++pos_;
        out->clear();

        while (pos_ < text_.size()) {
            char c = text_[pos_++];
            if (c == '"')
                return true;
            if (c != '\\') {
                out->push_back(c);
                continue;
            }

            if (pos_ >= text_.size())
                break;

            char escaped = text_[pos_++];
            switch (escaped) {
                case '"': out->push_back('"'); break;
                case '\\': out->push_back('\\'); break;
                case '/': out->push_back('/'); break;
                case 'b': out->push_back('\b'); break;
                case 'f': out->push_back('\f'); break;
                case 'n': out->push_back('\n'); break;
                case 'r': out->push_back('\r'); break;
                case 't': out->push_back('\t'); break;
                case 'u': {
                    if (pos_ + 4 > text_.size())
                        break;
                    unsigned int codepoint = 0;
                    bool valid = true;
                    for (int ctr = 0; ctr < 4; ++ctr) {
                        int digit = hex_value(text_[pos_ + ctr]);
                        if (digit < 0) {
                            valid = false;
                            break;
                        }
                        codepoint = (codepoint << 4) | static_cast<unsigned int>(digit);
                    }
                    if (!valid)
                        break;
                    pos_ += 4;

                    // Combine UTF-16 surrogate pairs when present.
                    if (codepoint >= 0xD800 && codepoint <= 0xDBFF && pos_ + 6 <= text_.size()
                        && text_[pos_] == '\\' && text_[pos_ + 1] == 'u') {
                        unsigned int low = 0;
                        bool low_valid = true;
                        for (int ctr = 0; ctr < 4; ++ctr) {
                            int digit = hex_value(text_[pos_ + 2 + ctr]);
                            if (digit < 0) {
                                low_valid = false;
                                break;
                            }
                            low = (low << 4) | static_cast<unsigned int>(digit);
                        }
                        if (low_valid && low >= 0xDC00 && low <= 0xDFFF) {
                            codepoint = 0x10000 + ((codepoint - 0xD800) << 10) + (low - 0xDC00);
                            pos_ += 6;
                        }
                    }

                    append_utf8(out, codepoint);
                    break;
                }
                default:
                    out->push_back(escaped);
                    break;
            }
        }

        if (error != nullptr)
            *error = "unterminated string";
        return false;
    }

    bool parse_bool(Value *out) {
        if (text_.compare(pos_, 4, "true") == 0) {
            pos_ += 4;
            out->type = Type::Bool;
            out->boolean = true;
            return true;
        }
        if (text_.compare(pos_, 5, "false") == 0) {
            pos_ += 5;
            out->type = Type::Bool;
            out->boolean = false;
            return true;
        }

        return false;
    }

    bool parse_null(Value *out) {
        if (text_.compare(pos_, 4, "null") == 0) {
            pos_ += 4;
            out->type = Type::Null;
            return true;
        }

        return false;
    }

    bool parse_number(Value *out, std::string *error) {
        size_t start = pos_;
        if (pos_ < text_.size() && text_[pos_] == '-')
            ++pos_;

        while (pos_ < text_.size()) {
            char c = text_[pos_];
            if ((c >= '0' && c <= '9') || c == '.' || c == 'e' || c == 'E'
                || c == '+' || c == '-') {
                ++pos_;
            } else {
                break;
            }
        }

        try {
            out->type = Type::Number;
            out->number = std::stod(text_.substr(start, pos_ - start));
        } catch (...) {
            if (error != nullptr)
                *error = "invalid JSON number";
            return false;
        }

        return true;
    }
};

inline bool parse(const std::string &text, Value *out, std::string *error) {
    Parser parser(text);
    return parser.parse(out, error);
}

inline std::string escape_string(const std::string &value) {
    std::ostringstream out;
    out << '"';
    for (unsigned char c : value) {
        switch (c) {
            case '"': out << "\\\""; break;
            case '\\': out << "\\\\"; break;
            case '\b': out << "\\b"; break;
            case '\f': out << "\\f"; break;
            case '\n': out << "\\n"; break;
            case '\r': out << "\\r"; break;
            case '\t': out << "\\t"; break;
            default:
                if (c < 0x20) {
                    static const char hex[] = "0123456789abcdef";
                    out << "\\u00" << hex[(c >> 4) & 0xF] << hex[c & 0xF];
                } else {
                    out << static_cast<char>(c);
                }
                break;
        }
    }
    out << '"';
    return out.str();
}

} // namespace jsonlite

#endif // SHOTBETTER_JSON_LITE_H
