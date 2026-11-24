/*
 * shotbetter-labeld: local CLIP-style image and text embedding helper.
 *
 * This executable is intentionally separate from the GTK application.  It
 * loads a user-supplied model pack, runs image or text inference with ONNX
 * Runtime, and prints raw normalized embeddings as JSON.  It knows nothing
 * about the photo library, thresholds, ranking or user corrections.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

#include "clip_tokenizer.h"
#include "json_lite.h"

#include <opencv2/core.hpp>
#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>

#if __has_include(<onnxruntime/onnxruntime_cxx_api.h>)
#include <onnxruntime/onnxruntime_cxx_api.h>
#else
#include <onnxruntime_cxx_api.h>
#endif

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <limits>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

#include <dirent.h>
#include <signal.h>
#include <sys/stat.h>

namespace {

const int EXIT_PACK_MISSING = 3;
const int EXIT_USAGE = 2;
const size_t MAX_EMBEDDING_SIZE = 16384;

struct Pack {
    std::string directory;
    std::string model_id;
    std::string license;
    int embedding_dim = 0;
    int image_height = 224;
    int image_width = 224;
    int context_length = 77;
    float mean[3] = { 0.48145466f, 0.4578275f, 0.40821073f };
    float standard_deviation[3] = { 0.26862954f, 0.26130258f, 0.27577711f };
    std::string resize_mode = "shortest_center_crop";
    std::string image_model = "image.onnx";
    std::string text_model = "text.onnx";
    std::string vocab = "vocab.json";
    std::string merges = "merges.txt";
    std::string image_input;
    std::string image_output;
    std::string text_input;
    std::string text_output;
    std::string text_pool = "eot";
};

struct SessionNames {
    std::vector<std::string> input_storage;
    std::vector<std::string> output_storage;
    std::vector<const char *> inputs;
    std::vector<const char *> outputs;
    std::vector<int64_t> first_input_shape;
    std::vector<ONNXTensorElementDataType> input_types;
    ONNXTensorElementDataType first_input_type = ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT;
};

struct Options {
    std::string pack;
    std::string mode;
    std::string argument;
    int threads = 0;
    bool probe = false;
    bool test_tokenizer = false;
    std::string tokenizer_reference;
    bool tokenize = false;
};

bool file_exists(const std::string &path) {
    struct stat info;
    return stat(path.c_str(), &info) == 0 && S_ISREG(info.st_mode);
}

bool directory_exists(const std::string &path) {
    struct stat info;
    return stat(path.c_str(), &info) == 0 && S_ISDIR(info.st_mode);
}

std::string join_path(const std::string &directory, const std::string &file) {
    if (directory.empty())
        return file;
    if (directory.back() == '/')
        return directory + file;
    return directory + "/" + file;
}

std::string home_directory() {
    const char *home = std::getenv("HOME");
    return (home != nullptr) ? std::string(home) : std::string();
}

std::string trim(const std::string &text) {
    size_t start = 0;
    while (start < text.size() && std::isspace(static_cast<unsigned char>(text[start])))
        ++start;
    size_t end = text.size();
    while (end > start && std::isspace(static_cast<unsigned char>(text[end - 1])))
        --end;
    return text.substr(start, end - start);
}

bool looks_like_pack(const std::string &directory) {
    return directory_exists(directory) && file_exists(join_path(directory, "pack.json"));
}

std::vector<std::string> subdirectories(const std::string &base) {
    std::vector<std::string> result;
    DIR *dir = opendir(base.c_str());
    if (dir == nullptr)
        return result;

    struct dirent *entry;
    while ((entry = readdir(dir)) != nullptr) {
        std::string name = entry->d_name;
        if (name == "." || name == "..")
            continue;
        std::string path = join_path(base, name);
        if (looks_like_pack(path))
            result.push_back(path);
    }
    closedir(dir);

    std::sort(result.begin(), result.end());
    return result;
}

std::string find_pack(const std::string &explicit_pack) {
    if (!explicit_pack.empty())
        return looks_like_pack(explicit_pack) ? explicit_pack : std::string();

    const char *from_environment = std::getenv("SHOTBETTER_LABEL_PACK");
    if (from_environment != nullptr && *from_environment != '\0') {
        std::string candidate = from_environment;
        if (looks_like_pack(candidate))
            return candidate;
    }

    std::vector<std::string> bases;
    std::string home = home_directory();
    if (!home.empty())
        bases.push_back(join_path(join_path(join_path(home, ".local"), "share"),
            "shotbetter/models/labels"));
    bases.push_back("/usr/local/share/shotbetter/models/labels");
    bases.push_back("/usr/share/shotbetter/models/labels");

    for (const std::string &base : bases) {
        if (looks_like_pack(base))
            return base;

        std::vector<std::string> children = subdirectories(base);
        if (!children.empty())
            return children.front();
    }

    return std::string();
}

bool read_file(const std::string &path, std::string *out) {
    std::ifstream stream(path);
    if (!stream)
        return false;

    std::stringstream buffer;
    buffer << stream.rdbuf();
    *out = buffer.str();
    return true;
}

bool read_float_array(const jsonlite::Value *value, float out[3], float fallback[3]) {
    for (int ctr = 0; ctr < 3; ++ctr)
        out[ctr] = fallback[ctr];

    if (value == nullptr || !value->is_array() || value->array.empty())
        return true;

    if (value->array.size() == 1) {
        float only = static_cast<float>(value->array[0].number);
        out[0] = out[1] = out[2] = only;
        return true;
    }

    if (value->array.size() < 3)
        return false;

    for (int ctr = 0; ctr < 3; ++ctr)
        out[ctr] = static_cast<float>(value->array[ctr].number);

    return true;
}

bool load_pack(const std::string &directory, Pack *pack, std::string *error) {
    std::string text;
    if (!read_file(join_path(directory, "pack.json"), &text)) {
        *error = "unable to read " + join_path(directory, "pack.json");
        return false;
    }

    jsonlite::Value root;
    std::string parse_error;
    if (!jsonlite::parse(text, &root, &parse_error) || !root.is_object()) {
        *error = "invalid pack.json: " + parse_error;
        return false;
    }

    pack->directory = directory;
    pack->model_id = root.string_or("model_id", "");
    pack->license = root.string_or("license", "");
    if (pack->model_id.empty()) {
        *error = "pack.json has no model_id";
        return false;
    }

    pack->embedding_dim = static_cast<int>(root.number_or("embedding_dim", 0));
    if (pack->embedding_dim <= 0 || static_cast<size_t>(pack->embedding_dim) > MAX_EMBEDDING_SIZE) {
        *error = "pack.json has an invalid embedding_dim";
        return false;
    }

    const jsonlite::Value *input_size = root.get("image_input_size");
    if (input_size != nullptr && input_size->is_number()) {
        int size = static_cast<int>(input_size->number);
        pack->image_height = pack->image_width = size;
    } else if (input_size != nullptr && input_size->is_array() && input_size->array.size() >= 2) {
        // [height, width]
        pack->image_height = static_cast<int>(input_size->array[0].number);
        pack->image_width = static_cast<int>(input_size->array[1].number);
    }
    if (pack->image_height <= 0 || pack->image_width <= 0) {
        *error = "pack.json has an invalid image_input_size";
        return false;
    }

    pack->context_length = static_cast<int>(root.number_or("context_length", 77));
    if (pack->context_length < 2 || pack->context_length > 1024) {
        *error = "pack.json has an invalid context_length";
        return false;
    }

    float default_mean[3] = { 0.48145466f, 0.4578275f, 0.40821073f };
    float default_std[3] = { 0.26862954f, 0.26130258f, 0.27577711f };
    if (!read_float_array(root.get("mean"), pack->mean, default_mean)) {
        *error = "pack.json mean must have 1 or 3 numbers";
        return false;
    }
    if (!read_float_array(root.get("std"), pack->standard_deviation, default_std)) {
        *error = "pack.json std must have 1 or 3 numbers";
        return false;
    }

    pack->resize_mode = root.string_or("resize_mode", "shortest_center_crop");
    pack->image_model = root.string_or("image_model", "image.onnx");
    pack->text_model = root.string_or("text_model", "text.onnx");
    pack->vocab = root.string_or("vocab", "vocab.json");
    pack->merges = root.string_or("merges", "merges.txt");
    pack->image_input = root.string_or("image_input", "");
    pack->image_output = root.string_or("image_output", "");
    pack->text_input = root.string_or("text_input", "");
    pack->text_output = root.string_or("text_output", "");
    pack->text_pool = root.string_or("text_pool", "eot");

    return true;
}

SessionNames read_session_names(Ort::Session &session) {
    SessionNames names;
    Ort::AllocatorWithDefaultOptions allocator;

    size_t input_count = session.GetInputCount();
    for (size_t ctr = 0; ctr < input_count; ++ctr) {
        auto allocated = session.GetInputNameAllocated(ctr, allocator);
        names.input_storage.emplace_back(allocated.get());
        names.input_types.push_back(session.GetInputTypeInfo(ctr).GetTensorTypeAndShapeInfo()
            .GetElementType());
    }

    size_t output_count = session.GetOutputCount();
    for (size_t ctr = 0; ctr < output_count; ++ctr) {
        auto allocated = session.GetOutputNameAllocated(ctr, allocator);
        names.output_storage.emplace_back(allocated.get());
    }

    for (const std::string &name : names.input_storage)
        names.inputs.push_back(name.c_str());
    for (const std::string &name : names.output_storage)
        names.outputs.push_back(name.c_str());

    if (input_count > 0) {
        auto shape = session.GetInputTypeInfo(0).GetTensorTypeAndShapeInfo().GetShape();
        names.first_input_shape = shape;
        names.first_input_type = session.GetInputTypeInfo(0).GetTensorTypeAndShapeInfo()
            .GetElementType();
    }

    return names;
}

bool load_session(Ort::Env &env, const std::string &path, int threads,
    std::unique_ptr<Ort::Session> *session, std::string *error) {
    if (!file_exists(path)) {
        *error = "model not found: " + path;
        return false;
    }

    Ort::SessionOptions options;
    options.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
    if (threads > 0)
        options.SetIntraOpNumThreads(threads);

    try {
        session->reset(new Ort::Session(env, path.c_str(), options));
    } catch (const std::exception &err) {
        *error = "unable to load " + path + ": " + err.what();
        return false;
    }

    return true;
}

bool normalize(std::vector<float> *values, std::string *error) {
    double norm = 0.0;
    for (float value : *values)
        norm += static_cast<double>(value) * value;

    if (!(norm > 0.0)) {
        *error = "model returned a zero embedding";
        return false;
    }

    float scale = static_cast<float>(1.0 / std::sqrt(norm));
    for (float &value : *values)
        value *= scale;

    return true;
}

bool extract_embedding(const Ort::Value &value, int expected_dim, const std::string &pool,
    const std::vector<int64_t> &token_ids, std::vector<float> *out, std::string *error) {
    auto shape = value.GetTensorTypeAndShapeInfo().GetShape();
    size_t total = 1;
    for (int64_t dimension : shape)
        total *= static_cast<size_t>(dimension > 0 ? dimension : 1);

    if (total == 0) {
        *error = "model returned an empty tensor";
        return false;
    }

    const float *data = value.GetTensorData<float>();

    if (shape.size() <= 2) {
        if (static_cast<int>(total) != expected_dim) {
            *error = "model output has " + std::to_string(total) + " values, expected "
                + std::to_string(expected_dim);
            return false;
        }
        out->assign(data, data + total);
        return true;
    }

    int64_t sequence = shape[shape.size() - 2];
    int64_t width = shape[shape.size() - 1];
    if (width <= 0 || static_cast<int>(width) > expected_dim) {
        *error = "model output has an unexpected shape";
        return false;
    }

    std::vector<float> pooled(static_cast<size_t>(width), 0.0f);
    if (pool == "mean") {
        size_t valid = 0;
        for (int64_t position = 0; position < sequence; ++position) {
            if (position < static_cast<int64_t>(token_ids.size())
                && token_ids[static_cast<size_t>(position)] == 0) {
                continue;
            }
            for (int64_t column = 0; column < width; ++column)
                pooled[static_cast<size_t>(column)] += data[position * width + column];
            ++valid;
        }
        if (valid == 0) {
            *error = "no valid tokens for mean pooling";
            return false;
        }
        for (float &value : pooled)
            value /= static_cast<float>(valid);
    } else {
        int64_t position = 0;
        if (pool == "eot" || pool == "last") {
            position = sequence - 1;
            for (int64_t ctr = sequence - 1; ctr >= 0; --ctr) {
                int64_t id = (ctr < static_cast<int64_t>(token_ids.size()))
                    ? token_ids[static_cast<size_t>(ctr)] : 0;
                if (id != 0) {
                    position = ctr;
                    break;
                }
            }
        }

        for (int64_t column = 0; column < width; ++column)
            pooled[static_cast<size_t>(column)] = data[position * width + column];
    }

    *out = pooled;
    return true;
}

struct PreparedImage {
    std::vector<float> data;
    int channels = 3;
    int height = 0;
    int width = 0;
};

bool prepare_image(const Pack &pack, const std::string &path, PreparedImage *out,
    std::string *error) {
    cv::Mat image = cv::imread(path, cv::IMREAD_COLOR);
    if (image.empty()) {
        *error = "unable to decode image " + path;
        return false;
    }

    int target_width = pack.image_width;
    int target_height = pack.image_height;
    int width = image.cols;
    int height = image.rows;

    cv::Mat resized;
    if (pack.resize_mode == "stretch") {
        cv::resize(image, resized, cv::Size(target_width, target_height), 0, 0,
            cv::INTER_CUBIC);
    } else {
        double scale = std::max(static_cast<double>(target_width) / width,
            static_cast<double>(target_height) / height);
        int resized_width = std::max(target_width, static_cast<int>(std::round(width * scale)));
        int resized_height = std::max(target_height, static_cast<int>(std::round(height * scale)));
        cv::resize(image, resized, cv::Size(resized_width, resized_height), 0, 0,
            cv::INTER_CUBIC);

        int left = (resized.cols - target_width) / 2;
        int top = (resized.rows - target_height) / 2;
        resized = resized(cv::Rect(left, top, target_width, target_height)).clone();
    }

    cv::Mat rgb;
    cv::cvtColor(resized, rgb, cv::COLOR_BGR2RGB);
    rgb.convertTo(rgb, CV_32FC3, 1.0 / 255.0);

    out->channels = 3;
    out->height = target_height;
    out->width = target_width;
    out->data.assign(static_cast<size_t>(3 * target_height * target_width), 0.0f);

    for (int y = 0; y < target_height; ++y) {
        const cv::Vec3f *row = rgb.ptr<cv::Vec3f>(y);
        for (int x = 0; x < target_width; ++x) {
            for (int channel = 0; channel < 3; ++channel) {
                float value = (row[x][channel] - pack.mean[channel]) / pack.standard_deviation[channel];
                size_t index = static_cast<size_t>(channel) * target_height * target_width
                    + static_cast<size_t>(y) * target_width + static_cast<size_t>(x);
                out->data[index] = value;
            }
        }
    }

    return true;
}

bool run_image(Ort::Session &session, SessionNames &names, const Pack &pack,
    const std::string &path, std::vector<float> *embedding, std::string *error) {
    PreparedImage image;
    if (!prepare_image(pack, path, &image, error))
        return false;

    bool nhwc = names.first_input_shape.size() == 4 && names.first_input_shape[3] == 3
        && names.first_input_shape[1] != 3;
    std::vector<int64_t> shape = nhwc
        ? std::vector<int64_t>{ 1, image.height, image.width, 3 }
        : std::vector<int64_t>{ 1, 3, image.height, image.width };

    std::vector<float> input_data;
    if (nhwc) {
        input_data.resize(image.data.size());
        for (int y = 0; y < image.height; ++y) {
            for (int x = 0; x < image.width; ++x) {
                for (int channel = 0; channel < 3; ++channel) {
                    size_t source = static_cast<size_t>(channel) * image.height * image.width
                        + static_cast<size_t>(y) * image.width + static_cast<size_t>(x);
                    size_t target = (static_cast<size_t>(y) * image.width + x) * 3
                        + static_cast<size_t>(channel);
                    input_data[target] = image.data[source];
                }
            }
        }
    } else {
        input_data = image.data;
    }

    Ort::MemoryInfo memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    std::vector<Ort::Value> inputs;
    inputs.push_back(Ort::Value::CreateTensor<float>(memory, input_data.data(),
        input_data.size(), shape.data(), shape.size()));

    std::vector<const char *> output_names;
    if (!pack.image_output.empty()) {
        output_names.push_back(pack.image_output.c_str());
    } else {
        output_names = names.outputs;
    }

    std::vector<Ort::Value> outputs;
    try {
        outputs = session.Run(Ort::RunOptions{ nullptr }, names.inputs.data(), inputs.data(),
            inputs.size(), output_names.data(), output_names.size());
    } catch (const std::exception &err) {
        *error = std::string("image inference failed: ") + err.what();
        return false;
    }

    if (outputs.empty()) {
        *error = "image model returned no outputs";
        return false;
    }

    if (!extract_embedding(outputs[0], pack.embedding_dim, "first", std::vector<int64_t>(),
        embedding, error)) {
        return false;
    }

    return normalize(embedding, error);
}

const char *const PROMPT_TEMPLATES[] = {
    "{q}",
    "a photo of {q}",
    "a photo of a {q}",
    "a close-up photo of {q}"
};

bool run_text(Ort::Session &session, SessionNames &names, const Pack &pack,
    const ClipTokenizer &tokenizer, const std::string &query, std::vector<float> *embedding,
    std::string *error) {
    std::vector<float> average(static_cast<size_t>(pack.embedding_dim), 0.0f);
    int prompt_count = 0;

    for (const char *template_text : PROMPT_TEMPLATES) {
        std::string prompt = template_text;
        size_t placeholder = prompt.find("{q}");
        if (placeholder != std::string::npos)
            prompt.replace(placeholder, 3, query);

        std::vector<int64_t> ids = tokenizer.encode(prompt);

        // Quantized CLIP text encoders are exported with int32 input_ids (the
        // Android/ONNX-Runtime quantizer produces that), while most float
        // exports use int64.  Read the element type from the graph instead of
        // assuming one.  Attention masks must also hide the padded context
        // window, otherwise the CLS/EOT pooling attends over pad tokens.
        int64_t last_content = static_cast<int64_t>(ids.size()) - 1;
        int end_token = tokenizer.end_token();
        for (int64_t ctr = static_cast<int64_t>(ids.size()) - 1; ctr >= 0; --ctr) {
            if (ids[static_cast<size_t>(ctr)] == end_token) {
                last_content = ctr;
                break;
            }
        }

        std::vector<std::vector<int64_t>> int64_inputs;
        std::vector<std::vector<int32_t>> int32_inputs;
        int64_inputs.reserve(names.input_storage.size());
        int32_inputs.reserve(names.input_storage.size());
        std::vector<Ort::Value> inputs;
        Ort::MemoryInfo memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator,
            OrtMemTypeDefault);

        for (size_t ctr = 0; ctr < names.input_storage.size(); ++ctr) {
            const std::string &name = names.input_storage[ctr];
            bool attention = name.find("attention") != std::string::npos
                || name.find("mask") != std::string::npos;
            bool use_ids = (ctr == 0) || name.find("input_ids") != std::string::npos
                || (!pack.text_input.empty() && name == pack.text_input);

            std::vector<int64_t> values(ids.size(), 0);
            if (use_ids) {
                values = ids;
            } else if (attention) {
                for (size_t position = 0; position < values.size(); ++position)
                    values[position] = static_cast<int64_t>(position)
                        <= last_content ? 1 : 0;
            }

            ONNXTensorElementDataType type = (ctr < names.input_types.size())
                ? names.input_types[ctr] : ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64;
            std::vector<int64_t> shape = { 1, static_cast<int64_t>(values.size()) };
            if (type == ONNX_TENSOR_ELEMENT_DATA_TYPE_INT32) {
                int32_inputs.emplace_back(values.begin(), values.end());
                std::vector<int32_t> &storage = int32_inputs.back();
                inputs.push_back(Ort::Value::CreateTensor<int32_t>(memory, storage.data(),
                    storage.size(), shape.data(), shape.size()));
            } else if (type == ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64
                || type == ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED) {
                int64_inputs.push_back(values);
                std::vector<int64_t> &storage = int64_inputs.back();
                inputs.push_back(Ort::Value::CreateTensor<int64_t>(memory, storage.data(),
                    storage.size(), shape.data(), shape.size()));
            } else {
                *error = "unsupported text input type for " + name;
                return false;
            }
        }

        std::vector<const char *> output_names;
        if (!pack.text_output.empty()) {
            output_names.push_back(pack.text_output.c_str());
        } else {
            output_names = names.outputs;
        }

        std::vector<Ort::Value> outputs;
        try {
            outputs = session.Run(Ort::RunOptions{ nullptr }, names.inputs.data(), inputs.data(),
                inputs.size(), output_names.data(), output_names.size());
        } catch (const std::exception &err) {
            *error = std::string("text inference failed: ") + err.what();
            return false;
        }

        if (outputs.empty()) {
            *error = "text model returned no outputs";
            return false;
        }

        std::vector<float> prompt_embedding;
        if (!extract_embedding(outputs[0], pack.embedding_dim, pack.text_pool, ids,
            &prompt_embedding, error)) {
            return false;
        }
        if (!normalize(&prompt_embedding, error))
            return false;

        for (size_t ctr = 0; ctr < average.size() && ctr < prompt_embedding.size(); ++ctr)
            average[ctr] += prompt_embedding[ctr];
        ++prompt_count;
    }

    if (prompt_count == 0) {
        *error = "no prompts were encoded";
        return false;
    }

    for (float &value : average)
        value /= static_cast<float>(prompt_count);

    if (!normalize(&average, error))
        return false;

    *embedding = average;
    return true;
}

bool load_tokenizer(const Pack &pack, ClipTokenizer *tokenizer, std::string *error) {
    return tokenizer->load(join_path(pack.directory, pack.vocab),
        join_path(pack.directory, pack.merges), pack.context_length, error);
}

std::string embedding_to_json(const std::vector<float> &embedding) {
    std::ostringstream out;
    out << '[';
    out << std::setprecision(9);
    for (size_t ctr = 0; ctr < embedding.size(); ++ctr) {
        if (ctr > 0)
            out << ',';
        out << embedding[ctr];
    }
    out << ']';
    return out.str();
}

std::string response_json(long long id, const std::string &model_id,
    const std::vector<float> &embedding) {
    std::ostringstream out;
    out << "{\"id\":" << id << ",\"model_id\":" << jsonlite::escape_string(model_id)
        << ",\"embedding\":" << embedding_to_json(embedding) << '}';
    return out.str();
}

std::string error_json(long long id, const std::string &message) {
    std::ostringstream out;
    out << "{\"id\":" << id << ",\"error\":" << jsonlite::escape_string(message) << '}';
    return out.str();
}

void print_usage() {
    std::cerr
        << "Usage: shotbetter-labeld [--pack DIR] [--threads N] image PATH\n"
        << "       shotbetter-labeld [--pack DIR] [--threads N] text QUERY\n"
        << "       shotbetter-labeld [--pack DIR] [--threads N] serve\n"
        << "       shotbetter-labeld --probe\n"
        << "       shotbetter-labeld --pack DIR --test-tokenizer [FILE]\n";
}

bool parse_options(int argc, char **argv, Options *options, std::string *error) {
    for (int ctr = 1; ctr < argc; ++ctr) {
        std::string argument = argv[ctr];
        if (argument == "--pack") {
            if (++ctr >= argc) {
                *error = "--pack requires a directory";
                return false;
            }
            options->pack = argv[ctr];
        } else if (argument == "--threads") {
            if (++ctr >= argc) {
                *error = "--threads requires a number";
                return false;
            }
            options->threads = std::atoi(argv[ctr]);
        } else if (argument == "--probe") {
            options->probe = true;
        } else if (argument == "--test-tokenizer") {
            options->test_tokenizer = true;
            if (ctr + 1 < argc && argv[ctr + 1][0] != '-')
                options->tokenizer_reference = argv[++ctr];
        } else if (argument == "--tokenize") {
            options->tokenize = true;
            if (++ctr >= argc) {
                *error = "--tokenize requires text";
                return false;
            }
            options->argument = argv[ctr];
        } else if (argument == "--help" || argument == "-h") {
            print_usage();
            std::exit(0);
        } else if (!argument.empty() && argument[0] == '-') {
            *error = "unknown option " + argument;
            return false;
        } else if (options->mode.empty()) {
            options->mode = argument;
        } else if (options->argument.empty()) {
            options->argument = argument;
        } else {
            *error = "unexpected argument " + argument;
            return false;
        }
    }

    return true;
}

bool run_tokenizer_test(const Pack &pack, const std::string &reference_path,
    std::string *error) {
    ClipTokenizer tokenizer;
    if (!load_tokenizer(pack, &tokenizer, error))
        return false;

    std::string text;
    if (!read_file(reference_path, &text)) {
        *error = "unable to read tokenizer reference " + reference_path;
        return false;
    }

    jsonlite::Value root;
    std::string parse_error;
    if (!jsonlite::parse(text, &root, &parse_error) || !root.is_array()) {
        *error = "tokenizer reference must be a JSON array: " + parse_error;
        return false;
    }

    int failures = 0;
    for (const jsonlite::Value &entry : root.array) {
        std::string input = entry.string_or("text", "");
        const jsonlite::Value *expected = entry.get("ids");
        if (input.empty() || expected == nullptr || !expected->is_array()) {
            *error = "tokenizer reference entry needs text and ids";
            return false;
        }

        std::vector<int64_t> actual = tokenizer.encode(input);
        bool matches = actual.size() == expected->array.size();
        if (matches) {
            for (size_t ctr = 0; ctr < actual.size(); ++ctr) {
                if (actual[ctr] != static_cast<int64_t>(expected->array[ctr].number)) {
                    matches = false;
                    break;
                }
            }
        }

        if (!matches) {
            ++failures;
            std::cerr << "tokenizer mismatch for \"" << input << "\"\n  expected:";
            for (const jsonlite::Value &value : expected->array)
                std::cerr << ' ' << static_cast<long long>(value.number);
            std::cerr << "\n  actual:  ";
            for (int64_t value : actual)
                std::cerr << ' ' << value;
            std::cerr << '\n';
        }
    }

    if (failures > 0) {
        *error = std::to_string(failures) + " tokenizer test(s) failed";
        return false;
    }

    std::cout << "tokenizer reference test passed (" << root.array.size() << " strings)\n";
    return true;
}

bool print_probe(const Options &options) {
    std::string pack = find_pack(options.pack);
    std::vector<std::string> providers = Ort::GetAvailableProviders();

    std::ostringstream out;
    out << "{\"ok\":true,\"pack_found\":" << (pack.empty() ? "false" : "true")
        << ",\"providers\":[";
    for (size_t ctr = 0; ctr < providers.size(); ++ctr) {
        if (ctr > 0)
            out << ',';
        out << jsonlite::escape_string(providers[ctr]);
    }
    out << "]}";
    std::cout << out.str() << std::endl;
    if (!pack.empty())
        std::cerr << "pack: " << pack << '\n';

    return true;
}

bool start_session(Ort::Env &env, const Pack &pack, int threads,
    std::unique_ptr<Ort::Session> *session, SessionNames *names, bool image,
    std::string *error) {
    std::string path = join_path(pack.directory, image ? pack.image_model : pack.text_model);
    if (!load_session(env, path, threads, session, error))
        return false;
    *names = read_session_names(**session);

    if (names->input_storage.empty()) {
        *error = "model has no inputs: " + path;
        return false;
    }

    return true;
}

void print_embedding(const std::string &model_id, const std::vector<float> &embedding) {
    std::cout << "{\"model_id\":" << jsonlite::escape_string(model_id)
        << ",\"embedding\":" << embedding_to_json(embedding) << '}' << std::endl;
}

int run_serve(const Options &options, const Pack &pack, Ort::Env &env) {
    std::unique_ptr<Ort::Session> image_session;
    std::unique_ptr<Ort::Session> text_session;
    SessionNames image_names;
    SessionNames text_names;
    ClipTokenizer tokenizer;
    std::string error;

    if (!start_session(env, pack, options.threads, &image_session, &image_names, true, &error)) {
        std::cerr << "shotbetter-labeld: " << error << '\n';
        return 1;
    }
    if (!start_session(env, pack, options.threads, &text_session, &text_names, false, &error)) {
        std::cerr << "shotbetter-labeld: " << error << '\n';
        return 1;
    }
    if (!load_tokenizer(pack, &tokenizer, &error)) {
        std::cerr << "shotbetter-labeld: " << error << '\n';
        return 1;
    }

    std::cerr << "shotbetter-labeld: serving pack " << pack.model_id << " from "
        << pack.directory << '\n';

    std::string line;
    while (std::getline(std::cin, line)) {
        line = trim(line);
        if (line.empty())
            continue;

        long long id = -1;
        try {
            jsonlite::Value request;
            std::string parse_error;
            if (!jsonlite::parse(line, &request, &parse_error) || !request.is_object()) {
                std::cout << error_json(id, "invalid request JSON: " + parse_error) << std::endl;
                continue;
            }

            if (request.has("id") && request.get("id")->is_number())
                id = static_cast<long long>(request.get("id")->number);

            std::string op = request.string_or("op", "");
            if (op == "image") {
                std::string path = request.string_or("path", "");
                if (path.empty()) {
                    std::cout << error_json(id, "image request has no path") << std::endl;
                    continue;
                }

                std::vector<float> embedding;
                if (!run_image(*image_session, image_names, pack, path, &embedding, &error)) {
                    std::cout << error_json(id, error) << std::endl;
                    continue;
                }
                std::cout << response_json(id, pack.model_id, embedding) << std::endl;
            } else if (op == "text") {
                std::string query = request.string_or("q", "");
                std::vector<float> embedding;
                if (!run_text(*text_session, text_names, pack, tokenizer, query, &embedding,
                    &error)) {
                    std::cout << error_json(id, error) << std::endl;
                    continue;
                }
                std::cout << response_json(id, pack.model_id, embedding) << std::endl;
            } else {
                std::cout << error_json(id, "unknown op '" + op + "'") << std::endl;
            }
        } catch (const std::exception &err) {
            std::cout << error_json(id, err.what()) << std::endl;
        }
    }

    return 0;
}

} // namespace

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_IGN);

    Options options;
    std::string error;
    if (!parse_options(argc, argv, &options, &error)) {
        std::cerr << "shotbetter-labeld: " << error << '\n';
        print_usage();
        return EXIT_USAGE;
    }

    if (options.probe)
        return print_probe(options) ? 0 : 1;

    std::string pack_directory = find_pack(options.pack);
    if (pack_directory.empty()) {
        std::cerr << "shotbetter-labeld: no label model pack found.\n"
            << "Expected pack.json in --pack, $SHOTBETTER_LABEL_PACK,\n"
            << "~/.local/share/shotbetter/models/labels/<id>/,\n"
            << "/usr/local/share/shotbetter/models/labels/<id>/ or\n"
            << "/usr/share/shotbetter/models/labels/<id>/.\n";
        return EXIT_PACK_MISSING;
    }

    Pack pack;
    if (!load_pack(pack_directory, &pack, &error)) {
        std::cerr << "shotbetter-labeld: " << error << '\n';
        return 1;
    }

    if (options.test_tokenizer) {
        std::string reference = options.tokenizer_reference;
        if (reference.empty())
            reference = "labeld/tests/tokenizer_reference.json";
        if (!run_tokenizer_test(pack, reference, &error)) {
            std::cerr << "shotbetter-labeld: " << error << '\n';
            return 1;
        }
        return 0;
    }

    if (options.tokenize) {
        ClipTokenizer tokenizer;
        if (!load_tokenizer(pack, &tokenizer, &error)) {
            std::cerr << "shotbetter-labeld: " << error << '\n';
            return 1;
        }
        std::vector<int64_t> ids = tokenizer.encode(options.argument);
        for (size_t ctr = 0; ctr < ids.size(); ++ctr) {
            if (ctr > 0)
                std::cout << ' ';
            std::cout << ids[ctr];
        }
        std::cout << '\n';
        return 0;
    }

    if (options.mode == "serve") {
        Ort::Env env(ORT_LOGGING_LEVEL_WARNING, "shotbetter-labeld");
        return run_serve(options, pack, env);
    }

    if (options.mode != "image" && options.mode != "text") {
        std::cerr << "shotbetter-labeld: expected image, text or serve\n";
        print_usage();
        return EXIT_USAGE;
    }

    if (options.argument.empty()) {
        std::cerr << "shotbetter-labeld: " << options.mode << " requires an argument\n";
        return EXIT_USAGE;
    }

    Ort::Env env(ORT_LOGGING_LEVEL_WARNING, "shotbetter-labeld");
    std::unique_ptr<Ort::Session> session;
    SessionNames names;
    std::string model_id = pack.model_id;
    std::vector<float> embedding;

    if (options.mode == "image") {
        if (!start_session(env, pack, options.threads, &session, &names, true, &error)) {
            std::cerr << "shotbetter-labeld: " << error << '\n';
            return 1;
        }
        if (!run_image(*session, names, pack, options.argument, &embedding, &error)) {
            std::cerr << "shotbetter-labeld: " << error << '\n';
            return 1;
        }
    } else {
        if (!start_session(env, pack, options.threads, &session, &names, false, &error)) {
            std::cerr << "shotbetter-labeld: " << error << '\n';
            return 1;
        }
        ClipTokenizer tokenizer;
        if (!load_tokenizer(pack, &tokenizer, &error)) {
            std::cerr << "shotbetter-labeld: " << error << '\n';
            return 1;
        }
        if (!run_text(*session, names, pack, tokenizer, options.argument, &embedding, &error)) {
            std::cerr << "shotbetter-labeld: " << error << '\n';
            return 1;
        }
    }

    print_embedding(model_id, embedding);
    return 0;
}
