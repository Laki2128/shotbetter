# Build the local face detection helper.
#
# The helper is independent of the Vala build.  ./build.sh invokes this
# Makefile after the application and plugins, and prints a skip message when
# OpenCV 4.5.4 or newer is not installed.

CXX ?= c++
CXXFLAGS ?= -O2 -g -pipe -std=c++17 -Wall -Wextra
OPENCV_PKG ?= opencv4
OPENCV_MIN_VERSION ?= 4.5.4

OPENCV_FOUND := $(shell pkg-config --exists '$(OPENCV_PKG) >= $(OPENCV_MIN_VERSION)' 2>/dev/null && echo yes)
OPENCV_CFLAGS := $(shell pkg-config --cflags $(OPENCV_PKG) 2>/dev/null)
OPENCV_LIBS := $(shell pkg-config --libs-only-L $(OPENCV_PKG) 2>/dev/null) \
	-lopencv_core -lopencv_imgproc -lopencv_imgcodecs \
	-lopencv_objdetect -lopencv_dnn -lopencv_flann

BIN := shotbetter-faced
SOURCE := shotbetter-faced.cpp

ifeq ($(strip $(OPENCV_FOUND)),)
all:
	@echo "Skipping shotbetter-faced: OpenCV 4.5.4 or newer was not found (pkg-config $(OPENCV_PKG))."
else
all: $(BIN)
endif

$(BIN): $(SOURCE)
	$(CXX) $(CXXFLAGS) $(OPENCV_CFLAGS) $(SOURCE) $(OPENCV_LIBS) -o $@

clean:
	@rm -f $(BIN)

.PHONY: all clean
