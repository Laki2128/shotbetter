PLUGIN := shotbetter-face-detection

SRC_FILES := \
	shotbetter-face-detection.vala

PKGS := gio-2.0
# posix is a Vala vapi only; it has no pkg-config module, so keep it out of the
# C compiler/linker package list.
EXTRA_VALA_PKGS := posix

EXTRA_DIST_FILES := \
	face-helper.cpp \
	models/README.md \
	models/LICENSE-YuNet \
	models/LICENSE-SFace \
	models/face_detection_yunet_2023mar.onnx \
	models/face_recognition_sface_2021dec.onnx

include ../Makefile.plugin.mk

# The actual detector and recognizer are in a small C++ helper because OpenCV
# has no Vala bindings and because we do not want a model crash to take down the
# host.  Build the helper only when OpenCV 4 is available; the Vala plugin still
# builds everywhere and reports the feature as unavailable if the helper or its
# models are missing.
HELPER := shotbetter-face-helper
HELPER_SOURCE := face-helper.cpp
OPENCV_CFLAGS ?= $(shell pkg-config --cflags opencv4 2>/dev/null)
# Link only the modules the helper uses.  Some distributions split OpenCV into
# many packages and "pkg-config --libs opencv4" assumes every dev library is
# installed; the helper only needs core, imgproc, imgcodecs, objdetect, dnn and
# flann.
OPENCV_LIBS ?= $(shell pkg-config --libs-only-L opencv4 2>/dev/null) \
	-lopencv_core -lopencv_imgproc -lopencv_imgcodecs \
	-lopencv_objdetect -lopencv_dnn -lopencv_flann
HELPER_CXXFLAGS := -O2 -g -pipe -std=c++17 $(OPENCV_CFLAGS)
OPENCV_FOUND := $(shell pkg-config --exists opencv4 2>/dev/null && echo yes)

ifeq ($(strip $(OPENCV_FOUND)),)
$(warning OpenCV 4 not found; building the face plugin without its helper)
else
all: $(HELPER)
endif

$(HELPER): $(HELPER_SOURCE)
	$(CXX) $(HELPER_CXXFLAGS) $(HELPER_SOURCE) $(OPENCV_LIBS) -o $@

clean: clean-helper

.PHONY: clean-helper
clean-helper:
	@rm -f $(HELPER)
