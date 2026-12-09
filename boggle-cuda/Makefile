NVCC ?= nvcc
CXX ?= g++
NVCCFLAGS ?= -O3 -std=c++17 -arch=sm_86

.PHONY: all check-host clean
all: boggle_gpu

boggle_gpu: boggle_gpu.cu
	$(NVCC) $(NVCCFLAGS) -o $@ $<

boggle_hostcheck: boggle_gpu.cu
	$(CXX) -std=c++17 -O2 -Wall -Wextra -Wpedantic -DHOST_ONLY -x c++ -o $@ $<

check-host: boggle_hostcheck
	python3 check_host.py ./boggle_hostcheck

clean:
	rm -f boggle_gpu boggle_hostcheck
