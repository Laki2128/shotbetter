/*
 * shotbetter-ocrd: local ONNX text recognition helper.
 *
 * This executable is intentionally separate from the GTK application.  It
 * loads a user-supplied OCR model pack, runs DBNet-style text detection and a
 * CTC recogniser with ONNX Runtime, and prints one JSON object on stdout.  It
 * never downloads anything and knows nothing about the photo library, search or
 * persistence.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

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
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

#include <dirent.h>
#include <sys/stat.h>

namespace {

const int EXIT_USAGE = 2;
const int EXIT_PACK_MISSING = 3;
const int EXIT_IMAGE = 4;
const int EXIT_INFERENCE = 5;

const int MAX_LINES = 5000;
const float DEFAULT_DET_MEAN[3] = { 0.485f, 0.456f, 0.406f };
const float DEFAULT_DET_STD[3] = { 0.229f, 0.224f, 0.225f };
const float DEFAULT_REC_MEAN[3] = { 0.5f, 0.5f, 0.5f };
const float DEFAULT_REC_STD[3] = { 0.5f, 0.5f, 0.5f };

struct Pack {
    std::string directory;
    std::string model_id;
    std::string license;
    std::string language = "en";
    std::string det_model = "det.onnx";
    std::string rec_model = "rec.onnx";
    std::string cls_model = "cls.onnx";
    std::string dictionary = "dict.txt";
    int det_input_size = 960;
    int det_fast_input_size = 640;
    float det_mean[3] = { DEFAULT_DET_MEAN[0], DEFAULT_DET_MEAN[1], DEFAULT_DET_MEAN[2] };
    float det_std[3] = { DEFAULT_DET_STD[0], DEFAULT_DET_STD[1], DEFAULT_DET_STD[2] };
    float det_threshold = 0.3f;
    float det_box_threshold = 0.6f;
    float det_unclip_ratio = 1.6f;
    float rec_mean[3] = { DEFAULT_REC_MEAN[0], DEFAULT_REC_MEAN[1], DEFAULT_REC_MEAN[2] };
    float rec_std[3] = { DEFAULT_REC_STD[0], DEFAULT_REC_STD[1], DEFAULT_REC_STD[2] };
    int rec_height = 48;
    int rec_width = 320;
    float cls_threshold = 0.9f;
    bool use_space_char = true;
};

struct SessionNames {
    std::vector<std::string> input_storage;
    std::vector<std::string> output_storage;
    std::vector<const char *> inputs;
    std::vector<const char *> outputs;
};

struct Options {
    std::string models;
    std::string module_dir;
    std::string image;
    int threads = 0;
    bool probe = false;
    bool fast = false;
    bool version = false;
};

struct DetectedBox {
    cv::Point2f points[4];
    float score = 0.0f;
    float min_x = 0.0f;
    float min_y = 0.0f;
    float max_x = 0.0f;
    float max_y = 0.0f;
};

struct OcrLine {
    std::string text;
    float confidence = 0.0f;
    float x = 0.0f;
    float y = 0.0f;
    float width = 0.0f;
    float height = 0.0f;
    int paragraph = 0;
    int line = 0;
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

std::string executable_directory(const char *argv0) {
    std::string path = (argv0 != nullptr) ? argv0 : "";
    if (path.empty())
        return std::string();

    if (path.find('/') == std::string::npos) {
        const char *from_path = std::getenv("PATH");
        if (from_path == nullptr)
            return std::string();

        std::string remainder = from_path;
        while (!remainder.empty()) {
            size_t separator = remainder.find(':');
            std::string entry = (separator == std::string::npos)
                ? remainder : remainder.substr(0, separator);
            if (!entry.empty()) {
                std::string candidate = join_path(entry, path);
                if (file_exists(candidate) || directory_exists(candidate))
                    return join_path(entry, ".");
            }
            if (separator == std::string::npos)
                break;
            remainder = remainder.substr(separator + 1);
        }

        return std::string();
    }

    size_t slash = path.find_last_of('/');
    if (slash == std::string::npos)
        return std::string();
    if (slash == 0)
        return "/";
    return path.substr(0, slash);
}

std::string parent_directory(const std::string &path) {
    if (path.empty() || path == "/")
        return std::string();
    size_t slash = path.find_last_of('/');
    if (slash == std::string::npos)
        return std::string();
    if (slash == 0)
        return "/";
    return path.substr(0, slash);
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

bool read_float_array(const jsonlite::Value *value, float out[3], const float fallback[3]) {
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

std::string pack_in(const std::string &base) {
    if (looks_like_pack(base))
        return base;

    // The standard install uses low/medium/high subdirectories.  Prefer the
    // balanced tier when the helper is pointed at the parent directory rather
    // than at one tier; the plugin always passes an exact tier directory.
    const char *preferred[] = { "medium", "low", "high" };
    for (const char *name : preferred) {
        std::string candidate = join_path(base, name);
        if (looks_like_pack(candidate))
            return candidate;
    }

    std::vector<std::string> children = subdirectories(base);
    if (!children.empty())
        return children.front();

    return std::string();
}

std::string find_pack(const Options &options, const std::string &exe_dir) {
    if (!options.models.empty()) {
        std::string candidate = pack_in(options.models);
        if (!candidate.empty())
            return candidate;
    }

    const char *from_environment = std::getenv("SHOTBETTER_OCR_MODELS");
    if (from_environment != nullptr && *from_environment != '\0') {
        std::string candidate = pack_in(from_environment);
        if (!candidate.empty())
            return candidate;
    }

    if (!exe_dir.empty()) {
        std::string source_tree = pack_in(join_path(exe_dir, "models"));
        if (!source_tree.empty())
            return source_tree;
    }

    if (!options.module_dir.empty()) {
        std::string module_pack = pack_in(join_path(options.module_dir, "models"));
        if (!module_pack.empty())
            return module_pack;

        std::string parent = parent_directory(options.module_dir);
        if (!parent.empty()) {
            std::string source_pack = pack_in(join_path(parent, "ocrd/models"));
            if (!source_pack.empty())
                return source_pack;
        }
    }

    std::string home = home_directory();
    if (!home.empty()) {
        std::string user_pack = pack_in(join_path(join_path(join_path(join_path(home,
            ".local"), "share"), "shotbetter/models"), "ocr"));
        if (!user_pack.empty())
            return user_pack;
    }

    std::string system_pack = pack_in("/usr/local/share/shotbetter/models/ocr");
    if (!system_pack.empty())
        return system_pack;

    system_pack = pack_in("/usr/share/shotbetter/models/ocr");
    return system_pack;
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
    if (pack->model_id.empty()) {
        *error = "pack.json has no model_id";
        return false;
    }

    pack->license = root.string_or("license", "");
    pack->language = root.string_or("language", "en");
    pack->det_model = root.string_or("det_model", "det.onnx");
    pack->rec_model = root.string_or("rec_model", "rec.onnx");
    pack->cls_model = root.string_or("cls_model", "cls.onnx");
    pack->dictionary = root.string_or("dictionary", "dict.txt");

    pack->det_input_size = static_cast<int>(root.number_or("det_input_size", 960));
    pack->det_fast_input_size = static_cast<int>(root.number_or("det_fast_input_size", 640));
    if (pack->det_input_size < 32 || pack->det_input_size > 4096
        || pack->det_fast_input_size < 32 || pack->det_fast_input_size > 4096) {
        *error = "pack.json has an invalid detection input size";
        return false;
    }

    if (!read_float_array(root.get("det_mean"), pack->det_mean, DEFAULT_DET_MEAN)
        || !read_float_array(root.get("det_std"), pack->det_std, DEFAULT_DET_STD)
        || !read_float_array(root.get("rec_mean"), pack->rec_mean, DEFAULT_REC_MEAN)
        || !read_float_array(root.get("rec_std"), pack->rec_std, DEFAULT_REC_STD)) {
        *error = "pack.json has an invalid normalisation array";
        return false;
    }

    pack->det_threshold = static_cast<float>(root.number_or("det_threshold", 0.3));
    pack->det_box_threshold = static_cast<float>(root.number_or("det_box_threshold", 0.6));
    pack->det_unclip_ratio = static_cast<float>(root.number_or("det_unclip_ratio", 1.6));
    pack->cls_threshold = static_cast<float>(root.number_or("cls_threshold", 0.9));

    pack->rec_height = static_cast<int>(root.number_or("rec_height", 48));
    pack->rec_width = static_cast<int>(root.number_or("rec_width", 320));
    if (pack->rec_height < 16 || pack->rec_height > 512
        || pack->rec_width < 16 || pack->rec_width > 2048) {
        *error = "pack.json has an invalid recognition input size";
        return false;
    }

    pack->use_space_char = root.bool_or("use_space_char", true);

    if (!file_exists(join_path(directory, pack->det_model))) {
        *error = "detection model not found: " + join_path(directory, pack->det_model);
        return false;
    }

    if (!file_exists(join_path(directory, pack->rec_model))) {
        *error = "recognition model not found: " + join_path(directory, pack->rec_model);
        return false;
    }

    if (!file_exists(join_path(directory, pack->dictionary))) {
        *error = "dictionary not found: " + join_path(directory, pack->dictionary);
        return false;
    }

    return true;
}

bool parse_options(int argc, char **argv, Options *options) {
    for (int ctr = 1; ctr < argc; ++ctr) {
        std::string argument = argv[ctr];
        if (argument == "--models") {
            if (++ctr >= argc)
                return false;
            options->models = argv[ctr];
        } else if (argument == "--module-dir") {
            if (++ctr >= argc)
                return false;
            options->module_dir = argv[ctr];
        } else if (argument == "--threads") {
            if (++ctr >= argc)
                return false;
            options->threads = std::atoi(argv[ctr]);
        } else if (argument == "--probe") {
            options->probe = true;
        } else if (argument == "--fast") {
            options->fast = true;
        } else if (argument == "--version") {
            options->version = true;
        } else if (argument == "--help") {
            return false;
        } else if (!argument.empty() && argument[0] == '-') {
            return false;
        } else if (options->image.empty()) {
            options->image = argument;
        } else {
            return false;
        }
    }

    if (options->version || options->probe)
        return true;

    return !options->image.empty();
}

void print_usage() {
    std::cerr << "usage: shotbetter-ocrd [--models DIR] [--module-dir DIR] "
                 "[--threads N] [--fast] [--probe | --version] IMAGE\n";
}

SessionNames read_session_names(Ort::Session &session) {
    SessionNames names;
    Ort::AllocatorWithDefaultOptions allocator;

    size_t input_count = session.GetInputCount();
    for (size_t ctr = 0; ctr < input_count; ++ctr) {
        auto allocated = session.GetInputNameAllocated(ctr, allocator);
        names.input_storage.emplace_back(allocated.get());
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

    return names;
}

bool load_session(Ort::Env &env, const std::string &path, int threads,
    std::unique_ptr<Ort::Session> *session, SessionNames *names, std::string *error) {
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

    *names = read_session_names(**session);
    if (names->input_storage.empty()) {
        *error = "model has no inputs: " + path;
        return false;
    }

    return true;
}

bool run_session(Ort::Session &session, const SessionNames &names,
    std::vector<float> &input_data, const std::vector<int64_t> &shape,
    std::vector<Ort::Value> *outputs, std::string *error) {
    Ort::MemoryInfo memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    Ort::Value input = Ort::Value::CreateTensor<float>(memory, input_data.data(),
        input_data.size(), shape.data(), shape.size());

    try {
        *outputs = session.Run(Ort::RunOptions{ nullptr }, names.inputs.data(), &input, 1,
            names.outputs.data(), names.outputs.size());
    } catch (const std::exception &err) {
        *error = std::string("inference failed: ") + err.what();
        return false;
    }

    if (outputs->empty()) {
        *error = "model returned no outputs";
        return false;
    }

    return true;
}

std::vector<std::string> read_dictionary(const Pack &pack) {
    std::vector<std::string> characters;
    std::ifstream stream(join_path(pack.directory, pack.dictionary));
    if (!stream)
        return characters;

    std::string line;
    while (std::getline(stream, line)) {
        if (!line.empty() && line.back() == '\r')
            line.pop_back();
        characters.push_back(line);
    }

    if (pack.use_space_char)
        characters.push_back(" ");

    return characters;
}

float point_distance(const cv::Point2f &left, const cv::Point2f &right) {
    return std::hypot(left.x - right.x, left.y - right.y);
}

void order_points(const cv::Point2f points[4], cv::Point2f ordered[4]) {
    std::vector<cv::Point2f> sorted(points, points + 4);
    std::sort(sorted.begin(), sorted.end(),
        [](const cv::Point2f &left, const cv::Point2f &right) { return left.x < right.x; });

    cv::Point2f left[2] = { sorted[0], sorted[1] };
    cv::Point2f right[2] = { sorted[2], sorted[3] };
    if (left[0].y > left[1].y)
        std::swap(left[0], left[1]);
    if (right[0].y > right[1].y)
        std::swap(right[0], right[1]);

    ordered[0] = left[0];
    ordered[1] = right[0];
    ordered[2] = right[1];
    ordered[3] = left[1];
}

bool preprocess_detection(const Pack &pack, const cv::Mat &image, int limit,
    std::vector<float> *data, cv::Size *resized_size, std::string *error) {
    int source_width = image.cols;
    int source_height = image.rows;
    if (source_width <= 0 || source_height <= 0) {
        *error = "empty image";
        return false;
    }

    double ratio = 1.0;
    int long_edge = std::max(source_width, source_height);
    if (long_edge > limit)
        ratio = static_cast<double>(limit) / long_edge;

    int resize_width = static_cast<int>(std::round(source_width * ratio / 32.0)) * 32;
    int resize_height = static_cast<int>(std::round(source_height * ratio / 32.0)) * 32;
    resize_width = std::max(32, resize_width);
    resize_height = std::max(32, resize_height);

    cv::Mat resized;
    cv::resize(image, resized, cv::Size(resize_width, resize_height), 0, 0, cv::INTER_LINEAR);

    cv::Mat rgb;
    cv::cvtColor(resized, rgb, cv::COLOR_BGR2RGB);
    rgb.convertTo(rgb, CV_32FC3, 1.0 / 255.0);

    data->assign(static_cast<size_t>(3) * resize_height * resize_width, 0.0f);
    for (int y = 0; y < resize_height; ++y) {
        const cv::Vec3f *row = rgb.ptr<cv::Vec3f>(y);
        for (int x = 0; x < resize_width; ++x) {
            for (int channel = 0; channel < 3; ++channel) {
                float value = (row[x][channel] - pack.det_mean[channel])
                    / pack.det_std[channel];
                size_t index = static_cast<size_t>(channel) * resize_height * resize_width
                    + static_cast<size_t>(y) * resize_width + static_cast<size_t>(x);
                (*data)[index] = value;
            }
        }
    }

    *resized_size = cv::Size(resize_width, resize_height);
    return true;
}

std::vector<DetectedBox> extract_boxes(const Pack &pack, Ort::Value &output,
    const cv::Size &predicted_size, const cv::Size &original_size) {
    std::vector<DetectedBox> boxes;

    std::vector<int64_t> shape = output.GetTensorTypeAndShapeInfo().GetShape();
    if (shape.size() < 2)
        return boxes;

    int height = static_cast<int>(shape[shape.size() - 2]);
    int width = static_cast<int>(shape[shape.size() - 1]);
    if (height <= 0 || width <= 0)
        return boxes;

    const float *raw = output.GetTensorData<float>();
    cv::Mat prediction(height, width, CV_32FC1, const_cast<float *>(raw));

    cv::Mat probabilities;
    double minimum = 0.0;
    double maximum = 0.0;
    cv::minMaxLoc(prediction, &minimum, &maximum);
    if (minimum < -0.01 || maximum > 1.01) {
        probabilities = prediction.clone();
        float *values = probabilities.ptr<float>();
        for (size_t ctr = 0; ctr < probabilities.total(); ++ctr)
            values[ctr] = 1.0f / (1.0f + std::exp(-values[ctr]));
    } else {
        probabilities = prediction.clone();
    }

    if (probabilities.cols != predicted_size.width
        || probabilities.rows != predicted_size.height) {
        cv::resize(probabilities, probabilities, predicted_size, 0, 0, cv::INTER_LINEAR);
    }

    cv::Mat bitmap;
    cv::threshold(probabilities, bitmap, pack.det_threshold, 255.0, cv::THRESH_BINARY);
    bitmap.convertTo(bitmap, CV_8UC1);

    std::vector<std::vector<cv::Point>> contours;
    std::vector<cv::Vec4i> hierarchy;
    cv::findContours(bitmap, contours, hierarchy, cv::RETR_LIST, cv::CHAIN_APPROX_SIMPLE);

    float scale_x = static_cast<float>(original_size.width) / predicted_size.width;
    float scale_y = static_cast<float>(original_size.height) / predicted_size.height;

    for (const std::vector<cv::Point> &contour : contours) {
        if (contour.size() < 4)
            continue;

        cv::RotatedRect rect = cv::minAreaRect(contour);
        if (rect.size.width < 3.0f || rect.size.height < 3.0f)
            continue;

        cv::Rect bounds = rect.boundingRect() & cv::Rect(0, 0, probabilities.cols,
            probabilities.rows);
        if (bounds.width <= 0 || bounds.height <= 0)
            continue;

        float score = static_cast<float>(cv::mean(probabilities(bounds))[0]);
        if (score < pack.det_box_threshold)
            continue;

        float area = rect.size.width * rect.size.height;
        float perimeter = 2.0f * (rect.size.width + rect.size.height);
        if (perimeter <= 0.0f)
            continue;

        float distance = area * pack.det_unclip_ratio / perimeter;
        rect.size.width += 2.0f * distance;
        rect.size.height += 2.0f * distance;
        if (rect.size.width < 3.0f || rect.size.height < 3.0f)
            continue;

        cv::Point2f corners[4];
        rect.points(corners);

        DetectedBox box;
        box.score = score;
        cv::Point2f ordered[4];
        order_points(corners, ordered);

        box.min_x = original_size.width;
        box.min_y = original_size.height;
        box.max_x = 0.0f;
        box.max_y = 0.0f;

        for (int ctr = 0; ctr < 4; ++ctr) {
            cv::Point2f mapped(ordered[ctr].x * scale_x, ordered[ctr].y * scale_y);
            mapped.x = std::max(0.0f, std::min(static_cast<float>(original_size.width),
                mapped.x));
            mapped.y = std::max(0.0f, std::min(static_cast<float>(original_size.height),
                mapped.y));
            box.points[ctr] = mapped;
            box.min_x = std::min(box.min_x, mapped.x);
            box.min_y = std::min(box.min_y, mapped.y);
            box.max_x = std::max(box.max_x, mapped.x);
            box.max_y = std::max(box.max_y, mapped.y);
        }

        if (box.max_x - box.min_x < 3.0f || box.max_y - box.min_y < 3.0f)
            continue;

        boxes.push_back(box);
    }

    std::sort(boxes.begin(), boxes.end(), [](const DetectedBox &left,
        const DetectedBox &right) {
        if (std::fabs(left.min_y - right.min_y) < 4.0f)
            return left.min_x < right.min_x;

        return left.min_y < right.min_y;
    });

    return boxes;
}

bool crop_box(const cv::Mat &image, const DetectedBox &box, cv::Mat *crop) {
    std::vector<cv::Point2f> points(box.points, box.points + 4);
    float crop_width = std::max(point_distance(points[0], points[1]),
        point_distance(points[1], points[2]));
    float crop_height = std::min(point_distance(points[0], points[1]),
        point_distance(points[1], points[2]));

    if (crop_width <= 0.0f || crop_height <= 0.0f)
        return false;

    if (crop_height / crop_width >= 1.5f)
        std::rotate(points.begin(), points.begin() + 1, points.end());

    crop_width = std::max(point_distance(points[0], points[1]),
        point_distance(points[1], points[2]));
    crop_height = std::min(point_distance(points[0], points[1]),
        point_distance(points[1], points[2]));
    if (crop_width < 2.0f || crop_height < 2.0f)
        return false;

    cv::Point2f source[4] = { points[0], points[1], points[2], points[3] };
    cv::Point2f destination[4] = {
        cv::Point2f(0.0f, 0.0f),
        cv::Point2f(crop_width, 0.0f),
        cv::Point2f(crop_width, crop_height),
        cv::Point2f(0.0f, crop_height)
    };

    cv::Mat transform = cv::getPerspectiveTransform(source, destination);
    cv::warpPerspective(image, *crop, transform,
        cv::Size(std::max(1, static_cast<int>(std::round(crop_width))),
            std::max(1, static_cast<int>(std::round(crop_height)))),
        cv::INTER_CUBIC, cv::BORDER_REPLICATE);

    if (crop->empty())
        return false;

    if (crop->rows * 1.0 / crop->cols >= 1.5)
        cv::rotate(*crop, *crop, cv::ROTATE_90_CLOCKWISE);

    return !crop->empty();
}

void maybe_rotate(cv::Mat &crop, Ort::Session &session, const SessionNames &names,
    const Pack &pack) {
    if (crop.empty())
        return;

    const int target_height = 48;
    const int target_width = 192;
    float ratio = crop.cols * 1.0f / crop.rows;
    int resized_width = std::max(1, std::min(target_width,
        static_cast<int>(std::ceil(target_height * ratio))));

    cv::Mat resized;
    cv::resize(crop, resized, cv::Size(resized_width, target_height), 0, 0, cv::INTER_LINEAR);

    cv::Mat rgb;
    cv::cvtColor(resized, rgb, cv::COLOR_BGR2RGB);

    std::vector<float> data(static_cast<size_t>(3) * target_height * target_width, 0.0f);
    for (int y = 0; y < target_height; ++y) {
        const cv::Vec3b *row = rgb.ptr<cv::Vec3b>(y);
        for (int x = 0; x < resized_width; ++x) {
            for (int channel = 0; channel < 3; ++channel) {
                float value = (row[x][channel] / 255.0f - 0.5f) / 0.5f;
                size_t index = static_cast<size_t>(channel) * target_height * target_width
                    + static_cast<size_t>(y) * target_width + static_cast<size_t>(x);
                data[index] = value;
            }
        }
    }

    std::vector<int64_t> shape = {
        1, 3, target_height, target_width
    };
    std::vector<Ort::Value> outputs;
    std::string error;
    if (!run_session(session, names, data, shape, &outputs, &error)) {
        std::cerr << "shotbetter-ocrd: angle classifier failed: " << error << std::endl;
        return;
    }

    auto output_shape = outputs[0].GetTensorTypeAndShapeInfo().GetShape();
    if (output_shape.empty())
        return;

    int classes = static_cast<int>(output_shape.back());
    if (classes < 2)
        return;

    const float *values = outputs[0].GetTensorData<float>();
    if (values[1] > pack.cls_threshold)
        cv::rotate(crop, crop, cv::ROTATE_180);
}

bool prepare_recognition(const Pack &pack, const cv::Mat &crop,
    std::vector<float> *data) {
    if (crop.empty() || crop.cols <= 0 || crop.rows <= 0)
        return false;

    int target_height = pack.rec_height;
    int target_width = pack.rec_width;
    float ratio = crop.cols * 1.0f / crop.rows;
    int resized_width = std::max(1, std::min(target_width,
        static_cast<int>(std::ceil(target_height * ratio))));

    cv::Mat resized;
    cv::resize(crop, resized, cv::Size(resized_width, target_height), 0, 0, cv::INTER_LINEAR);

    cv::Mat rgb;
    cv::cvtColor(resized, rgb, cv::COLOR_BGR2RGB);

    data->assign(static_cast<size_t>(3) * target_height * target_width, 0.0f);
    for (int y = 0; y < target_height; ++y) {
        const cv::Vec3b *row = rgb.ptr<cv::Vec3b>(y);
        for (int x = 0; x < resized_width; ++x) {
            for (int channel = 0; channel < 3; ++channel) {
                float value = (row[x][channel] / 255.0f - pack.rec_mean[channel])
                    / pack.rec_std[channel];
                size_t index = static_cast<size_t>(channel) * target_height * target_width
                    + static_cast<size_t>(y) * target_width + static_cast<size_t>(x);
                (*data)[index] = value;
            }
        }
    }

    return true;
}

bool recognize(Ort::Session &session, const SessionNames &names, const Pack &pack,
    const std::vector<std::string> &characters, const cv::Mat &crop, std::string *text,
    float *confidence, std::string *error) {
    std::vector<float> data;
    if (!prepare_recognition(pack, crop, &data)) {
        *error = "unable to prepare the recognition crop";
        return false;
    }

    std::vector<int64_t> shape = { 1, 3, pack.rec_height, pack.rec_width };
    std::vector<Ort::Value> outputs;
    if (!run_session(session, names, data, shape, &outputs, error))
        return false;

    std::vector<int64_t> output_shape = outputs[0].GetTensorTypeAndShapeInfo().GetShape();
    if (output_shape.size() < 2) {
        *error = "recognition model returned an unexpected shape";
        return false;
    }

    int64_t expected_classes = static_cast<int64_t>(characters.size()) + 1;
    int64_t sequence = 0;
    int64_t classes = 0;
    bool layout = true;

    if (output_shape.size() == 2) {
        sequence = output_shape[0];
        classes = output_shape[1];
    } else {
        int64_t rows = output_shape[output_shape.size() - 2];
        int64_t columns = output_shape[output_shape.size() - 1];
        if (columns == expected_classes) {
            sequence = rows;
            classes = columns;
        } else if (rows == expected_classes) {
            sequence = columns;
            classes = rows;
            layout = false;
        } else {
            sequence = rows;
            classes = columns;
        }
    }

    if (sequence <= 0 || classes <= 0) {
        *error = "recognition model returned an empty tensor";
        return false;
    }

    const float *raw = outputs[0].GetTensorData<float>();
    std::vector<float> probabilities(
        static_cast<size_t>(sequence) * static_cast<size_t>(classes));

    double minimum = 0.0;
    double maximum = 0.0;
    for (int64_t ctr = 0; ctr < sequence * classes; ++ctr) {
        double value = raw[ctr];
        if (ctr == 0 || value < minimum)
            minimum = value;
        if (ctr == 0 || value > maximum)
            maximum = value;
    }

    bool logits = (minimum < -0.01 || maximum > 1.01);
    for (int64_t t = 0; t < sequence; ++t) {
        for (int64_t c = 0; c < classes; ++c) {
            int64_t source = layout
                ? t * classes + c
                : c * sequence + t;
            probabilities[static_cast<size_t>(t * classes + c)] = raw[source];
        }
    }

    if (logits) {
        for (int64_t t = 0; t < sequence; ++t) {
            float *row = probabilities.data() + static_cast<size_t>(t * classes);
            float largest = row[0];
            for (int64_t c = 1; c < classes; ++c)
                largest = std::max(largest, row[c]);

            double sum = 0.0;
            for (int64_t c = 0; c < classes; ++c) {
                row[c] = std::exp(row[c] - largest);
                sum += row[c];
            }
            if (sum > 0.0) {
                for (int64_t c = 0; c < classes; ++c)
                    row[c] /= static_cast<float>(sum);
            }
        }
    }

    text->clear();
    int64_t previous = 0;
    double total_confidence = 0.0;
    int emitted = 0;

    for (int64_t t = 0; t < sequence; ++t) {
        const float *row = probabilities.data() + static_cast<size_t>(t * classes);
        int64_t index = 0;
        float best = row[0];
        for (int64_t c = 1; c < classes; ++c) {
            if (row[c] > best) {
                best = row[c];
                index = c;
            }
        }

        if (index == 0) {
            previous = 0;
            continue;
        }

        if (index == previous) {
            previous = index;
            continue;
        }

        previous = index;
        if (index - 1 < static_cast<int64_t>(characters.size())) {
            *text += characters[static_cast<size_t>(index - 1)];
            total_confidence += best;
            emitted++;
        }
    }

    *confidence = (emitted > 0) ? static_cast<float>(total_confidence / emitted) : 0.0f;
    return true;
}

void assign_groups(std::vector<OcrLine> *lines) {
    std::sort(lines->begin(), lines->end(), [](const OcrLine &left, const OcrLine &right) {
        if (std::fabs(left.y - right.y) < 0.01f)
            return left.x < right.x;

        return left.y < right.y;
    });

    int paragraph = 0;
    int line = 0;
    float last_bottom = -1.0f;
    float last_height = 0.0f;

    for (OcrLine &entry : *lines) {
        if (last_bottom >= 0.0f
            && entry.y > last_bottom + last_height * 0.6f) {
            paragraph++;
            line = 0;
        }

        entry.paragraph = paragraph;
        entry.line = line++;
        last_bottom = entry.y + entry.height;
        last_height = entry.height;
    }
}

} // namespace

int main(int argc, char **argv) {
    Options options;
    if (!parse_options(argc, argv, &options)) {
        print_usage();
        return EXIT_USAGE;
    }

    if (options.version) {
        std::cout << "shotbetter-ocrd 1.0" << std::endl;
        return 0;
    }

    std::string exe_dir = executable_directory(argv[0]);
    std::string pack_directory = find_pack(options, exe_dir);

    if (options.probe) {
        std::ostringstream out;
        out << std::fixed << std::setprecision(2);
        out << "{\"helper\":\"shotbetter-ocrd\",\"opencv\":"
            << jsonlite::escape_string(CV_VERSION)
            << ",\"onnxruntime\":" << jsonlite::escape_string(OrtGetApiBase()->GetVersionString())
            << ",\"pack\":" << jsonlite::escape_string(pack_directory);

        Pack pack;
        std::string pack_error;
        bool loaded = !pack_directory.empty()
            && load_pack(pack_directory, &pack, &pack_error);

        if (loaded) {
            try {
                Ort::Env env(ORT_LOGGING_LEVEL_WARNING, "shotbetter-ocrd-probe");
                std::unique_ptr<Ort::Session> session;
                SessionNames names;
                std::string session_error;

                if (!load_session(env, join_path(pack.directory, pack.det_model), 1,
                    &session, &names, &session_error)) {
                    loaded = false;
                    pack_error = session_error;
                }

                session.reset();
                if (loaded && !load_session(env, join_path(pack.directory, pack.rec_model),
                    1, &session, &names, &session_error)) {
                    loaded = false;
                    pack_error = session_error;
                }
            } catch (const std::exception &err) {
                loaded = false;
                pack_error = err.what();
            }

            if (loaded && read_dictionary(pack).empty()) {
                loaded = false;
                pack_error = "the dictionary is empty";
            }
        }

        out << ",\"available\":" << (loaded ? "true" : "false");
        if (loaded) {
            out << ",\"model_id\":" << jsonlite::escape_string(pack.model_id)
                << ",\"language\":" << jsonlite::escape_string(pack.language)
                << ",\"license\":" << jsonlite::escape_string(pack.license)
                << ",\"languages\":[" << jsonlite::escape_string(pack.language) << "]";
        } else {
            out << ",\"error\":" << jsonlite::escape_string(pack_directory.empty()
                ? std::string("no OCR model pack found") : pack_error);
        }
        out << "}";
        std::cout << out.str() << std::endl;
        return 0;
    }

    if (pack_directory.empty()) {
        std::cerr << "shotbetter-ocrd: no OCR model pack found" << std::endl;
        return EXIT_PACK_MISSING;
    }

    Pack pack;
    std::string pack_error;
    if (!load_pack(pack_directory, &pack, &pack_error)) {
        std::cerr << "shotbetter-ocrd: " << pack_error << std::endl;
        return EXIT_PACK_MISSING;
    }

    cv::Mat image = cv::imread(options.image, cv::IMREAD_COLOR);
    if (image.empty()) {
        std::cerr << "shotbetter-ocrd: unable to decode image " << options.image << std::endl;
        return EXIT_IMAGE;
    }

    try {
        Ort::Env env(ORT_LOGGING_LEVEL_WARNING, "shotbetter-ocrd");

        std::unique_ptr<Ort::Session> det_session;
        SessionNames det_names;
        std::string error;
        if (!load_session(env, join_path(pack.directory, pack.det_model), options.threads,
            &det_session, &det_names, &error)) {
            std::cerr << "shotbetter-ocrd: " << error << std::endl;
            return EXIT_PACK_MISSING;
        }

        std::unique_ptr<Ort::Session> rec_session;
        SessionNames rec_names;
        if (!load_session(env, join_path(pack.directory, pack.rec_model), options.threads,
            &rec_session, &rec_names, &error)) {
            std::cerr << "shotbetter-ocrd: " << error << std::endl;
            return EXIT_PACK_MISSING;
        }

        std::unique_ptr<Ort::Session> cls_session;
        SessionNames cls_names;
        bool has_cls = file_exists(join_path(pack.directory, pack.cls_model));
        if (has_cls && !load_session(env, join_path(pack.directory, pack.cls_model),
            options.threads, &cls_session, &cls_names, &error)) {
            std::cerr << "shotbetter-ocrd: " << error << " (angle classifier ignored)"
                << std::endl;
            has_cls = false;
            cls_session.reset();
        }

        std::vector<std::string> characters = read_dictionary(pack);
        if (characters.empty()) {
            std::cerr << "shotbetter-ocrd: the dictionary is empty" << std::endl;
            return EXIT_PACK_MISSING;
        }

        int limit = options.fast ? pack.det_fast_input_size : pack.det_input_size;

        std::vector<float> det_data;
        cv::Size det_size;
        if (!preprocess_detection(pack, image, limit, &det_data, &det_size, &error)) {
            std::cerr << "shotbetter-ocrd: " << error << std::endl;
            return EXIT_INFERENCE;
        }

        std::vector<int64_t> det_shape = { 1, 3, det_size.height, det_size.width };
        std::vector<Ort::Value> det_outputs;
        if (!run_session(*det_session, det_names, det_data, det_shape, &det_outputs, &error)) {
            std::cerr << "shotbetter-ocrd: " << error << std::endl;
            return EXIT_INFERENCE;
        }

        std::vector<DetectedBox> boxes = extract_boxes(pack, det_outputs[0], det_size,
            image.size());
        if (boxes.empty()) {
            std::ostringstream out;
            out << "{\"model_id\":" << jsonlite::escape_string(pack.model_id)
                << ",\"engine\":\"onnx\",\"language\":"
                << jsonlite::escape_string(pack.language)
                << ",\"width\":" << image.cols << ",\"height\":" << image.rows
                << ",\"lines\":[]}";
            std::cout << out.str() << std::endl;
            return 0;
        }

        std::vector<OcrLine> lines;
        for (const DetectedBox &box : boxes) {
            if (static_cast<int>(lines.size()) >= MAX_LINES)
                break;

            cv::Mat crop;
            if (!crop_box(image, box, &crop))
                continue;

            if (has_cls)
                maybe_rotate(crop, *cls_session, cls_names, pack);

            std::string text;
            float confidence = 0.0f;
            if (!recognize(*rec_session, rec_names, pack, characters, crop, &text,
                &confidence, &error)) {
                std::cerr << "shotbetter-ocrd: " << error << std::endl;
                return EXIT_INFERENCE;
            }

            if (text.empty() || text.find_first_not_of(" \t\r\n") == std::string::npos)
                continue;

            OcrLine line;
            line.text = text;
            line.confidence = confidence;
            line.x = std::max(0.0f, std::min(1.0f, box.min_x / image.cols));
            line.y = std::max(0.0f, std::min(1.0f, box.min_y / image.rows));
            line.width = std::max(0.0f, std::min(1.0f - line.x,
                (box.max_x - box.min_x) / image.cols));
            line.height = std::max(0.0f, std::min(1.0f - line.y,
                (box.max_y - box.min_y) / image.rows));
            lines.push_back(line);
        }

        assign_groups(&lines);

        std::ostringstream out;
        out << std::fixed << std::setprecision(6);
        out << "{\"model_id\":" << jsonlite::escape_string(pack.model_id)
            << ",\"engine\":\"onnx\",\"language\":" << jsonlite::escape_string(pack.language)
            << ",\"width\":" << image.cols << ",\"height\":" << image.rows
            << ",\"lines\":[";
        for (size_t ctr = 0; ctr < lines.size(); ++ctr) {
            const OcrLine &line = lines[ctr];
            if (ctr > 0)
                out << ',';
            out << "{\"text\":" << jsonlite::escape_string(line.text)
                << ",\"confidence\":" << line.confidence
                << ",\"x\":" << line.x << ",\"y\":" << line.y
                << ",\"w\":" << line.width << ",\"h\":" << line.height
                << ",\"block\":0,\"paragraph\":" << line.paragraph
                << ",\"line\":" << line.line << '}';
        }
        out << "]}";
        std::cout << out.str() << std::endl;
    } catch (const std::exception &err) {
        std::cerr << "shotbetter-ocrd: " << err.what() << std::endl;
        return EXIT_INFERENCE;
    }

    return 0;
}
