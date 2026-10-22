/*
 * Copyright 2026
 *
 * Local face detection and recognition helper for Shotbetter.
 *
 * This program intentionally lives outside the Vala plugin and the GTK host:
 * OpenCV is a C++ library, model loading is relatively expensive, and keeping
 * inference in another process means a bad model or a crash cannot take down
 * the photo library.  The plugin talks to this helper over stdin/stdout.
 *
 * Protocol, one request per line:
 *
 *   <absolute-image-path>\t<exif-orientation 1-8>\t<thorough 0|1>\n
 *
 * Response:
 *
 *   face\t<x>\t<y>\t<w>\t<h>\t<confidence>\t<quality>\t<dimension>\t<e0> <e1> ...
 *   ...
 *   end\t<face-count>\n
 *
 * Boxes are normalized to 0..1 in display orientation.  On a recoverable
 * error the helper writes "error\t<message>\n" followed by "end\t0\n".
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

#include <opencv2/core.hpp>
#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>
#include <opencv2/objdetect.hpp>

#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

namespace {

struct Options {
    std::string model_dir;
    std::string image_path;
    int orientation = 1;
    bool thorough = false;
    bool server = false;
    bool valid = true;
};

std::string executable_dir(const char *argv0) {
    try {
        std::filesystem::path path(argv0);
        if (path.has_parent_path())
            return std::filesystem::absolute(path.parent_path()).string();
    } catch (...) {
    }

    return ".";
}

cv::Mat apply_orientation(const cv::Mat &source, int orientation) {
    cv::Mat result = source;

    switch (orientation) {
        case 2:
            cv::flip(result, result, 1);
            break;

        case 3:
            cv::rotate(result, result, cv::ROTATE_180);
            break;

        case 4:
            cv::flip(result, result, 0);
            break;

        case 5:
            cv::transpose(result, result);
            cv::flip(result, result, 1);
            break;

        case 6:
            cv::rotate(result, result, cv::ROTATE_90_CLOCKWISE);
            break;

        case 7:
            cv::transpose(result, result);
            cv::flip(result, result, 0);
            break;

        case 8:
            cv::rotate(result, result, cv::ROTATE_90_COUNTERCLOCKWISE);
            break;

        case 1:
        default:
            break;
    }

    return result;
}

std::string sanitize_message(const std::string &message) {
    std::string result;
    result.reserve(message.size());

    for (char c : message) {
        if (c == '\t' || c == '\n' || c == '\r')
            result.push_back(' ');
        else
            result.push_back(c);
    }

    return result;
}

class FaceEngine {
    public:
        FaceEngine(const std::string &model_dir) {
            std::filesystem::path dir(model_dir);
            std::string detector_path =
                (dir / "face_detection_yunet_2023mar.onnx").string();
            std::string recognizer_path =
                (dir / "face_recognition_sface_2021dec.onnx").string();

            if (!std::filesystem::exists(detector_path))
                throw std::runtime_error("missing face detector model: " + detector_path);
            if (!std::filesystem::exists(recognizer_path))
                throw std::runtime_error("missing face recognition model: " + recognizer_path);

            detector = cv::FaceDetectorYN::create(
                detector_path, "", cv::Size(320, 320), 0.75f, 0.3f, 5000);
            recognizer = cv::FaceRecognizerSF::create(recognizer_path, "");

            if (detector.empty() || recognizer.empty())
                throw std::runtime_error("unable to load face models");
        }

        void analyze(const std::string &path, int orientation, bool thorough,
            std::ostream &out) {
            cv::Mat image = cv::imread(path,
                cv::IMREAD_COLOR | cv::IMREAD_IGNORE_ORIENTATION);
            if (image.empty()) {
                out << "error\tunable to read image\nend\t0\n" << std::flush;
                return;
            }

            image = apply_orientation(image, orientation);
            if (image.empty()) {
                out << "error\tunable to apply orientation\nend\t0\n" << std::flush;
                return;
            }

            cv::Mat detection_image = image;
            double scale = 1.0;
            const int max_dimension = thorough ? 2400 : 1600;
            const int largest = std::max(image.cols, image.rows);
            if (largest > max_dimension) {
                scale = static_cast<double>(max_dimension) / largest;
                cv::resize(image, detection_image, cv::Size(), scale, scale,
                    cv::INTER_AREA);
            }

            detector->setScoreThreshold(thorough ? 0.55f : 0.70f);
            detector->setInputSize(detection_image.size());

            cv::Mat faces;
            detector->detect(detection_image, faces);

            int count = 0;
            if (!faces.empty()) {
                const double min_size = thorough ? 16.0 : 24.0;

                for (int i = 0; i < faces.rows; i++) {
                    cv::Mat original_face(1, 15, CV_32F);
                    for (int column = 0; column < 15; column++)
                        original_face.at<float>(0, column) = faces.at<float>(i, column);

                    original_face.at<float>(0, 0) /= static_cast<float>(scale);
                    original_face.at<float>(0, 1) /= static_cast<float>(scale);
                    original_face.at<float>(0, 2) /= static_cast<float>(scale);
                    original_face.at<float>(0, 3) /= static_cast<float>(scale);
                    for (int column = 4; column < 14; column++)
                        original_face.at<float>(0, column) /= static_cast<float>(scale);

                    double x = original_face.at<float>(0, 0);
                    double y = original_face.at<float>(0, 1);
                    double width = original_face.at<float>(0, 2);
                    double height = original_face.at<float>(0, 3);
                    double confidence = original_face.at<float>(0, 14);

                    x = std::max(0.0, std::min(x, static_cast<double>(image.cols)));
                    y = std::max(0.0, std::min(y, static_cast<double>(image.rows)));
                    width = std::min(width, image.cols - x);
                    height = std::min(height, image.rows - y);

                    if (width < min_size || height < min_size)
                        continue;

                    cv::Mat aligned;
                    recognizer->alignCrop(image, original_face, aligned);
                    if (aligned.empty())
                        continue;

                    cv::Mat feature;
                    recognizer->feature(aligned, feature);
                    if (feature.empty())
                        continue;

                    feature = feature.reshape(1, 1);
                    double norm = cv::norm(feature, cv::NORM_L2);
                    if (norm > 0.0)
                        feature /= norm;

                    cv::Mat gray;
                    cv::cvtColor(aligned, gray, cv::COLOR_BGR2GRAY);
                    cv::Mat laplacian;
                    cv::Laplacian(gray, laplacian, CV_64F);
                    cv::Scalar mean;
                    cv::Scalar stddev;
                    cv::meanStdDev(laplacian, mean, stddev);
                    double quality = stddev[0] * stddev[0];

                    int dimension = feature.cols;
                    out << "face\t"
                        << std::setprecision(9)
                        << (x / image.cols) << '\t'
                        << (y / image.rows) << '\t'
                        << (width / image.cols) << '\t'
                        << (height / image.rows) << '\t'
                        << confidence << '\t'
                        << quality << '\t'
                        << dimension << '\t';

                    const float *values = feature.ptr<float>(0);
                    for (int column = 0; column < dimension; column++) {
                        if (column > 0)
                            out << ' ';
                        out << values[column];
                    }
                    out << '\n';

                    count++;
                }
            }

            out << "end\t" << count << '\n' << std::flush;
        }

    private:
        cv::Ptr<cv::FaceDetectorYN> detector;
        cv::Ptr<cv::FaceRecognizerSF> recognizer;
};

void print_usage(const char *program) {
    std::cerr << "Usage: " << program << " [--model-dir DIR] [--server]\n"
              << "       " << program << " [--model-dir DIR] --image PATH "
              << "[--orientation N] [--thorough]\n";
}

bool parse_options(int argc, char **argv, Options &options) {
    options.model_dir = executable_dir(argv[0]) + "/models";

    for (int i = 1; i < argc; i++) {
        std::string argument = argv[i];

        if (argument == "--model-dir" && i + 1 < argc) {
            options.model_dir = argv[++i];
        } else if (argument == "--image" && i + 1 < argc) {
            options.image_path = argv[++i];
        } else if (argument == "--orientation" && i + 1 < argc) {
            options.orientation = std::atoi(argv[++i]);
        } else if (argument == "--thorough") {
            options.thorough = true;
        } else if (argument == "--server") {
            options.server = true;
        } else if (argument == "--help" || argument == "-h") {
            print_usage(argv[0]);
            options.valid = false;
            return false;
        } else {
            std::cerr << "Unknown argument: " << argument << "\n";
            print_usage(argv[0]);
            options.valid = false;
            return false;
        }
    }

    if (!options.server && options.image_path.empty()) {
        print_usage(argv[0]);
        options.valid = false;
        return false;
    }

    return true;
}

void analyze_line(FaceEngine &engine, const std::string &line, std::ostream &out) {
    std::size_t first = line.find('\t');
    std::size_t second = (first == std::string::npos)
        ? std::string::npos : line.find('\t', first + 1);

    std::string path = (first == std::string::npos) ? line : line.substr(0, first);
    int orientation = 1;
    bool thorough = false;

    if (first != std::string::npos) {
        std::string orientation_text = (second == std::string::npos)
            ? line.substr(first + 1)
            : line.substr(first + 1, second - first - 1);
        orientation = std::atoi(orientation_text.c_str());

        if (second != std::string::npos) {
            std::string thorough_text = line.substr(second + 1);
            thorough = std::atoi(thorough_text.c_str()) != 0;
        }
    }

    if (path.empty()) {
        out << "error\tempty image path\nend\t0\n" << std::flush;
        return;
    }

    try {
        engine.analyze(path, orientation, thorough, out);
    } catch (const std::exception &error) {
        out << "error\t" << sanitize_message(error.what()) << "\nend\t0\n"
            << std::flush;
    }
}

} // namespace

int main(int argc, char **argv) {
    Options options;
    if (!parse_options(argc, argv, options))
        return options.valid ? 0 : 2;

    try {
        FaceEngine engine(options.model_dir);

        if (options.server) {
            std::string line;
            while (std::getline(std::cin, line)) {
                if (line.empty())
                    continue;
                if (line == "quit")
                    break;

                analyze_line(engine, line, std::cout);
            }
        } else {
            analyze_line(engine,
                options.image_path + "\t" + std::to_string(options.orientation)
                    + "\t" + (options.thorough ? "1" : "0"),
                std::cout);
        }
    } catch (const std::exception &error) {
        std::cerr << "face helper: " << error.what() << "\n";
        return 2;
    }

    return 0;
}
