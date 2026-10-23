/*
 * Local face detection and embedding helper for Shotbetter.
 *
 * This executable is deliberately separate from the GTK application.  It uses
 * OpenCV's YuNet detector and SFace recognizer, prints one JSON object on
 * stdout, and keeps diagnostics on stderr.  A model or inference failure can
 * therefore never take down the photo manager.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <iomanip>
#include <iostream>
#include <limits>
#include <sstream>
#include <string>
#include <vector>

#include <opencv2/core.hpp>
#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>
#include <opencv2/objdetect.hpp>

namespace {

const char *DETECTOR_FILE = "face_detection_yunet_2023mar.onnx";
const char *EMBEDDER_FILE = "face_recognition_sface_2021dec.onnx";
const char *MODEL_ID = "yunet-2023mar+sface-2021dec";

const float DETECTION_THRESHOLD = 0.7f;
const int MIN_FACE_SIZE = 40;
const int MAX_LONG_EDGE = 1280;
const size_t EMBEDDING_SIZE = 128;

struct Face {
    float x = 0.0f;
    float y = 0.0f;
    float width = 0.0f;
    float height = 0.0f;
    float confidence = 0.0f;
    float landmarks[10] = { 0.0f };
    std::vector<float> embedding;
};

std::string home_models_dir() {
    const char *home = std::getenv("HOME");
    if (home == nullptr || *home == '\0')
        return "";

    return std::string(home) + "/.local/share/shotbetter/models/faces";
}

void add_model_dir(std::vector<std::string> &dirs, const std::string &dir) {
    if (dir.empty())
        return;

    if (std::find(dirs.begin(), dirs.end(), dir) == dirs.end())
        dirs.push_back(dir);
}

std::vector<std::string> model_dirs(const std::string &explicit_dir) {
    std::vector<std::string> dirs;

    add_model_dir(dirs, explicit_dir);

    const char *from_environment = std::getenv("SHOTBETTER_FACE_MODELS");
    if (from_environment != nullptr)
        add_model_dir(dirs, from_environment);

    add_model_dir(dirs, home_models_dir());
    add_model_dir(dirs, "/usr/share/shotbetter/models/faces");
    add_model_dir(dirs, "/usr/local/share/shotbetter/models/faces");
    // Older installed builds placed the models next to the plugin binary.
    add_model_dir(dirs, "/usr/lib/shotbetter/plugins/builtin/models");
    add_model_dir(dirs, "/usr/local/lib/shotbetter/plugins/builtin/models");
    add_model_dir(dirs, "/usr/lib/shotbetter/models/faces");

    return dirs;
}

bool file_exists(const std::string &path) {
    FILE *file = std::fopen(path.c_str(), "rb");
    if (file == nullptr)
        return false;

    std::fclose(file);

    return true;
}

std::string find_model(const std::string &filename,
    const std::vector<std::string> &dirs) {
    for (const std::string &dir : dirs) {
        std::string path = dir;
        if (!path.empty() && path.back() != '/')
            path += '/';
        path += filename;

        if (file_exists(path))
            return path;
    }

    return "";
}

std::string models_hint(const std::vector<std::string> &dirs) {
    std::ostringstream message;
    message << "face models not found (expected " << DETECTOR_FILE << " and "
            << EMBEDDER_FILE << " in:";
    for (const std::string &dir : dirs)
        message << " " << dir;
    message << ")";

    return message.str();
}

double clamp01(double value) {
    if (value < 0.0)
        return 0.0;
    if (value > 1.0)
        return 1.0;

    return value;
}

void print_face(const Face &face) {
    std::cout << "{\"x\":" << std::fixed << std::setprecision(6) << face.x
              << ",\"y\":" << face.y
              << ",\"w\":" << face.width
              << ",\"h\":" << face.height
              << ",\"confidence\":" << face.confidence
              << ",\"landmarks\":[";

    for (int ctr = 0; ctr < 10; ctr++) {
        if (ctr > 0)
            std::cout << ',';
        std::cout << face.landmarks[ctr];
    }

    std::cout << "],\"embedding\":[";
    std::cout << std::setprecision(8);
    for (size_t ctr = 0; ctr < face.embedding.size(); ctr++) {
        if (ctr > 0)
            std::cout << ',';
        std::cout << face.embedding[ctr];
    }

    std::cout << "]}";
}

void print_result(int image_width, int image_height,
    const std::vector<Face> &faces) {
    std::cout << "{\"model_id\":\"" << MODEL_ID << "\",\"image_w\":"
              << image_width << ",\"image_h\":" << image_height
              << ",\"faces\":[";

    for (size_t ctr = 0; ctr < faces.size(); ctr++) {
        if (ctr > 0)
            std::cout << ',';
        print_face(faces[ctr]);
    }

    std::cout << "]}" << std::endl;
}

int usage() {
    std::cerr << "usage: shotbetter-faced [--models <dir>] <image-path>\n"
              << "       shotbetter-faced [--models <dir>] --probe\n";
    return 2;
}

std::vector<Face> detect_and_embed(const cv::Mat &original,
    const cv::Mat &working, const std::string &detector_path,
    const std::string &embedder_path) {
    cv::Ptr<cv::FaceDetectorYN> detector = cv::FaceDetectorYN::create(
        detector_path, "", working.size(), DETECTION_THRESHOLD, 0.3f, 5000);
    detector->setInputSize(working.size());

    cv::Mat detected;
    detector->detect(working, detected);

    cv::Ptr<cv::FaceRecognizerSF> recognizer = cv::FaceRecognizerSF::create(
        embedder_path, "");

    std::vector<Face> faces;
    if (detected.empty())
        return faces;

    double scale_x = static_cast<double>(original.cols)
        / static_cast<double>(working.cols);
    double scale_y = static_cast<double>(original.rows)
        / static_cast<double>(working.rows);

    for (int row_index = 0; row_index < detected.rows; row_index++) {
        cv::Mat row = detected.row(row_index);

        float confidence = row.at<float>(0, 14);
        if (confidence < DETECTION_THRESHOLD)
            continue;

        float x = row.at<float>(0, 0);
        float y = row.at<float>(0, 1);
        float width = row.at<float>(0, 2);
        float height = row.at<float>(0, 3);

        // The minimum size is specified on the orientation-corrected original
        // image, not on the downscaled working copy.
        double original_width = width * scale_x;
        double original_height = height * scale_y;
        if (std::min(original_width, original_height) < MIN_FACE_SIZE)
            continue;

        cv::Mat aligned;
        recognizer->alignCrop(working, row, aligned);
        if (aligned.empty())
            continue;

        cv::Mat feature;
        recognizer->feature(aligned, feature);
        if (feature.empty() || feature.total() != EMBEDDING_SIZE)
            continue;

        std::vector<float> embedding;
        embedding.reserve(EMBEDDING_SIZE);
        double norm = 0.0;
        for (int ctr = 0; ctr < static_cast<int>(EMBEDDING_SIZE); ctr++) {
            float value = feature.at<float>(0, ctr);
            embedding.push_back(value);
            norm += static_cast<double>(value) * value;
        }

        norm = std::sqrt(norm);
        if (norm <= std::numeric_limits<double>::epsilon())
            continue;

        for (float &value : embedding)
            value = static_cast<float>(value / norm);

        Face face;
        face.x = static_cast<float>(clamp01(
            static_cast<double>(x) / working.cols));
        face.y = static_cast<float>(clamp01(
            static_cast<double>(y) / working.rows));
        face.width = static_cast<float>(clamp01(
            static_cast<double>(width) / working.cols));
        face.height = static_cast<float>(clamp01(
            static_cast<double>(height) / working.rows));

        // Clamp the bottom/right edge after normalising, so a box that touches
        // the image border remains drawable.
        if (face.x + face.width > 1.0f)
            face.width = 1.0f - face.x;
        if (face.y + face.height > 1.0f)
            face.height = 1.0f - face.y;

        face.confidence = confidence;
        for (int ctr = 0; ctr < 5; ctr++) {
            face.landmarks[ctr * 2] = static_cast<float>(clamp01(
                static_cast<double>(row.at<float>(0, 4 + ctr * 2))
                / working.cols));
            face.landmarks[ctr * 2 + 1] = static_cast<float>(clamp01(
                static_cast<double>(row.at<float>(0, 5 + ctr * 2))
                / working.rows));
        }

        face.embedding = embedding;
        faces.push_back(face);
    }

    return faces;
}

} // namespace

int main(int argc, char **argv) {
    std::string explicit_models_dir;
    std::string image_path;
    bool probe = false;

    for (int ctr = 1; ctr < argc; ctr++) {
        std::string argument = argv[ctr];
        if (argument == "--probe") {
            probe = true;
        } else if (argument == "--models") {
            if (ctr + 1 >= argc) {
                std::cerr << "shotbetter-faced: --models requires a directory\n";
                return usage();
            }
            explicit_models_dir = argv[++ctr];
        } else if (argument == "--help" || argument == "-h") {
            return usage();
        } else if (!argument.empty() && argument[0] == '-') {
            std::cerr << "shotbetter-faced: unknown option " << argument << "\n";
            return usage();
        } else if (image_path.empty()) {
            image_path = argument;
        } else {
            std::cerr << "shotbetter-faced: unexpected argument " << argument << "\n";
            return usage();
        }
    }

    std::vector<std::string> dirs = model_dirs(explicit_models_dir);
    std::string detector_path = find_model(DETECTOR_FILE, dirs);
    std::string embedder_path = find_model(EMBEDDER_FILE, dirs);
    bool models_found = !detector_path.empty() && !embedder_path.empty();

    if (probe) {
        std::cout << "{\"ok\":true,\"models_found\":"
                  << (models_found ? "true" : "false") << "}" << std::endl;

        return 0;
    }

    if (!models_found) {
        std::cerr << "shotbetter-faced: " << models_hint(dirs) << "\n";
        return 3;
    }

    if (image_path.empty()) {
        std::cerr << "shotbetter-faced: missing image path\n";
        return usage();
    }

    cv::Mat image = cv::imread(image_path, cv::IMREAD_COLOR);
    if (image.empty()) {
        std::cerr << "shotbetter-faced: unable to read image " << image_path
                  << "\n";
        return 4;
    }

    // OpenCV applies the EXIF orientation while decoding JPEGs, so image is
    // already in display orientation here.
    int original_width = image.cols;
    int original_height = image.rows;

    cv::Mat working = image;
    int long_edge = std::max(working.cols, working.rows);
    if (long_edge > MAX_LONG_EDGE) {
        double scale = static_cast<double>(MAX_LONG_EDGE) / long_edge;
        cv::Mat resized;
        cv::resize(working, resized, cv::Size(),
            scale, scale, cv::INTER_AREA);
        working = resized;
    }

    std::vector<Face> faces;
    try {
        faces = detect_and_embed(image, working, detector_path, embedder_path);
    } catch (const cv::Exception &error) {
        std::cerr << "shotbetter-faced: inference failed: " << error.what()
                  << "\n";
        return 5;
    }

    print_result(original_width, original_height, faces);

    return 0;
}
