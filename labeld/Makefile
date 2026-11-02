# Build the local CLIP-style label helper.
#
# The helper is independent of the Vala build.  ./build.sh invokes this
# Makefile after the application and plugins, and prints a skip message when
# OpenCV and the ONNX Runtime development files are not installed.

CXX ?= c++
CXXFLAGS ?= -O2 -g -pipe -std=c++17 -Wall -Wextra
OPENCV_PKG ?= opencv4
OPENCV_MIN_VERSION ?= 4.0.0

OPENCV_FOUND := $(shell pkg-config --exists '$(OPENCV_PKG) >= $(OPENCV_MIN_VERSION)' 2>/dev/null && echo yes)
OPENCV_CFLAGS ?= $(shell pkg-config --cflags $(OPENCV_PKG) 2>/dev/null)
OPENCV_LIBS ?= $(shell pkg-config --libs-only-L $(OPENCV_PKG) 2>/dev/null) \
	-lopencv_core -lopencv_imgproc -lopencv_imgcodecs

ONNX_PKG_FOUND := $(shell pkg-config --exists onnxruntime 2>/dev/null && echo yes)
ONNX_HEADER := $(firstword $(wildcard \
	/usr/include/onnxruntime/onnxruntime_cxx_api.h \
	/usr/local/include/onnxruntime/onnxruntime_cxx_api.h \
	/usr/include/onnxruntime_cxx_api.h \
	/usr/local/include/onnxruntime_cxx_api.h))
ONNX_FOUND ?= $(if $(ONNX_PKG_FOUND),yes,$(if $(ONNX_HEADER),yes,))
ONNX_CFLAGS ?= $(shell pkg-config --cflags onnxruntime 2>/dev/null)
ifeq ($(strip $(ONNX_CFLAGS)),)
ifneq ($(findstring /usr/include/onnxruntime/,$(ONNX_HEADER)),)
ONNX_CFLAGS := -I/usr/include/onnxruntime
endif
ifneq ($(findstring /usr/local/include/onnxruntime/,$(ONNX_HEADER)),)
ONNX_CFLAGS := -I/usr/local/include/onnxruntime
endif
endif
ONNX_LIBS ?= -lonnxruntime

BIN := shotbetter-labeld
SOURCES := shotbetter-labeld.cpp clip_tokenizer.cpp
OBJECTS := $(SOURCES:.cpp=.o)
HEADERS := clip_tokenizer.h json_lite.h

ifeq ($(strip $(OPENCV_FOUND)),)
all:
	@echo "Skipping shotbetter-labeld: OpenCV $(OPENCV_MIN_VERSION) or newer was not found (pkg-config $(OPENCV_PKG))."
else ifeq ($(strip $(ONNX_FOUND)),)
all:
	@echo "Skipping shotbetter-labeld: ONNX Runtime development files were not found."
else
all: $(BIN)
endif

$(BIN): $(OBJECTS)
	$(CXX) $(OBJECTS) $(OPENCV_LIBS) $(ONNX_LIBS) -o $@

%.o: %.cpp $(HEADERS)
	$(CXX) $(CXXFLAGS) $(OPENCV_CFLAGS) $(ONNX_CFLAGS) -c $< -o $@

clean:
	@rm -f $(BIN) $(OBJECTS)

.PHONY: all clean
