// Experimental CUDA backend for octonion/boggle (2026-10).
// V2: sharded 64-bit counters, adjustable with BOGGLE_CUDA_SHARDS.
// Do not replace the original boggle_cuda.cu until correctness is verified.
// Place alongside boggle.cpp and compile with:
// nvcc -O3 -std=c++17 -arch=sm_86 -Xcompiler=-pthread boggle_cuda_v2.cu -o boggle_cuda_v2
//
// Reuse the CPU project's EXACT parsing, trie, dice, ranking and CSV code.
// This temporary inclusion can be refactored into a shared header after
// the GPU implementation has been validated against the CPU implementation.
#define main boggle_cpu_reference_main
#include "boggle.cpp"
#undef main
#include <cuda_runtime.h>
#include <cstdio>
#include <sstream>

namespace {

void cuda_check(cudaError_t status, const char* expression, const char* file, int line) {
    if (status == cudaSuccess) return;
    std::ostringstream message;
    message << file << ':' << line << " CUDA error for " << expression << ": "
            << cudaGetErrorString(status);
    throw std::runtime_error(message.str());
}
#define CUDA_CHECK(expr) cuda_check((expr), #expr, __FILE__, __LINE__)

struct Edge { uint8_t a, b; };

// These definitions exactly duplicate splitmix64/PCG32 in boggle.cpp.
__device__ __forceinline__ uint64_t gpu_splitmix64(uint64_t x) {
    x += 0x9e3779b97f4a7c15ULL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return x ^ (x >> 31);
}
struct GpuRng {
    uint64_t state;
    __device__ __forceinline__ uint32_t next() {
        uint64_t old = state;
        state = old * 6364136223846793005ULL + 1442695040888963407ULL;
        uint32_t x = static_cast<uint32_t>(((old >> 18u) ^ old) >> 27u);
        uint32_t rot = static_cast<uint32_t>(old >> 59u);
        return (x >> rot) | (x << ((0u - rot) & 31u));
    }
    __device__ __forceinline__ uint32_t uniform(uint32_t bound) {
        uint32_t threshold = (0u - bound) % bound;
        for (;;) {
            uint32_t x = next();
            if (x >= threshold) return x % bound;
        }
    }
};

// One CUDA block handles one board at a time. The board's deduplication
// bitmap resides in shared memory, and is therefore cheap and race-free
// across blocks. No false positives, no approximate counts, no dependence
// on the scheduling order of different blocks.
__global__ void boggle_kernel(const Trie::Node* __restrict__ nodes,
                              const uint32_t* __restrict__ pairs,
                              const uint8_t* __restrict__ dice_faces,
                              const uint32_t* __restrict__ neighbor_masks,
                              const Edge* __restrict__ edges,
                              uint32_t nedges, uint32_t nsquares,
                              uint32_t nwords, uint32_t nshards, uint64_t seed,
                              uint64_t nboards,
                              unsigned long long* __restrict__ counts) {
    extern __shared__ uint32_t seen_bits[];
    __shared__ uint8_t board[25];
    __shared__ uint8_t permutation[25];

    const unsigned bitmap_words = (nwords + 31u) / 32u;
    // Each block updates only one counter shard, avoiding cross-block
    // contention for popular words when there are enough shards.
    unsigned long long* shard_counts =
        counts + size_t(blockIdx.x % nshards) * nwords;
    for (uint64_t board_id = blockIdx.x; board_id < nboards;
         board_id += gridDim.x) {
        for (unsigned i = threadIdx.x; i < bitmap_words; i += blockDim.x)
            seen_bits[i] = 0;

        if (threadIdx.x == 0) {
            GpuRng rng{gpu_splitmix64(seed ^ gpu_splitmix64(board_id))};
            for (unsigned i = 0; i < nsquares; ++i)
                permutation[i] = static_cast<uint8_t>(i);
            for (unsigned i = nsquares - 1; i > 0; --i) {
                unsigned j = rng.uniform(i + 1);
                uint8_t temp = permutation[i];
                permutation[i] = permutation[j];
                permutation[j] = temp;
            }
            for (unsigned i = 0; i < nsquares; ++i)
                board[i] = dice_faces[6u * permutation[i] + rng.uniform(6)];
        }
        __syncthreads();

        // A thread handles a directed adjacent-tile pair. Each subsequent
        // DFS is sequential, but distinct pairs run in parallel.
        for (unsigned e = threadIdx.x; e < nedges; e += blockDim.x) {
            const Edge edge = edges[e];
            const uint32_t root = pairs[26u * board[edge.a] + board[edge.b]];
            if (root == 0xffffffffu) continue;

            // Iterative DFS (maximum Boggle path length: 25 tiles).
            // Frames are private to each thread, not shared with other DFSes.
            uint32_t node_stack[25];
            uint32_t used_stack[25];
            uint32_t pending_stack[25];
            node_stack[0] = root;
            used_stack[0] = (1u << edge.a) | (1u << edge.b);
            pending_stack[0] = neighbor_masks[edge.b] & ~used_stack[0];
            int depth = 0;

            // Every accepted dictionary word occupies >=3 tiles, so there
            // cannot be a terminal at the initial two-tile state.
            while (depth >= 0) {
                const uint32_t todo = pending_stack[depth];
                if (todo == 0) {
                    --depth;
                    continue;
                }
                const unsigned square = __ffs(static_cast<int>(todo)) - 1u;
                pending_stack[depth] = todo & (todo - 1u);

                const Trie::Node parent = nodes[node_stack[depth]];
                const unsigned letter = board[square];
                const uint32_t bit = 1u << letter;
                if (!(parent.mask & bit)) continue;

                const uint32_t child = parent.first_child
                       + __popc(parent.mask & (bit - 1u));
                const uint32_t used = used_stack[depth] | (1u << square);
                ++depth;
                node_stack[depth] = child;
                used_stack[depth] = used;
                pending_stack[depth] = neighbor_masks[square] & ~used;

                const uint32_t word = nodes[child].word;
                if (word != 0xffffffffu) {
                    const uint32_t word_bit = 1u << (word & 31u);
                    const uint32_t old = atomicOr(&seen_bits[word >> 5], word_bit);
                    if (!(old & word_bit))
                        atomicAdd(&shard_counts[word], 1ULL);
                }
            }
        }
        // All threads must be finished before the next board's bitmap reset.
        __syncthreads();
    }
}

// Sum exact 64-bit shard counts on the GPU before copying the compact result.
__global__ void reduce_shards(const unsigned long long* __restrict__ shards,
                              unsigned long long* __restrict__ totals,
                              uint32_t nwords, uint32_t nshards) {
    const uint32_t word = blockIdx.x * blockDim.x + threadIdx.x;
    if (word >= nwords) return;
    unsigned long long sum = 0;
    for (uint32_t i = 0; i < nshards; ++i)
        sum += shards[size_t(i) * nwords + word];
    totals[word] = sum;
}

// Minimal RAII holder to avoid leaking GPU memory on ordinary failures.
struct GpuMemory {
    void* pointer = nullptr;
    explicit GpuMemory(size_t bytes) {
        CUDA_CHECK(cudaMalloc(&pointer, bytes));
    }
    ~GpuMemory() { if (pointer) cudaFree(pointer); }
    GpuMemory(const GpuMemory&) = delete;
    GpuMemory& operator=(const GpuMemory&) = delete;
    template<class T> T* as() { return static_cast<T*>(pointer); }
    template<class T> const T* as_const() const { return static_cast<const T*>(pointer); }
};

} // namespace

int main(int argc, char** argv) {
    try {
        const Options opt = arguments(argc, argv);
        const auto start_loading = std::chrono::steady_clock::now();
        const Dice dice = load_dice(opt.cubes);
        const Trie trie(opt.dictionary, opt.min_length);
        const uint32_t n = static_cast<uint32_t>(dice.faces.size());
        const uint32_t nwords = static_cast<uint32_t>(trie.words.size());

        std::vector<uint8_t> flat_faces;
        flat_faces.reserve(n * 6);
        for (const auto& cube : dice.faces)
            flat_faces.insert(flat_faces.end(), cube.begin(), cube.end());

        std::vector<Edge> edges;
        for (uint32_t j = 0; j < n; ++j)
            for (uint32_t k = 0; k < n; ++k)
                if (dice.neighbors[j] & (1u << k))
                    edges.push_back({static_cast<uint8_t>(j), static_cast<uint8_t>(k)});

        GpuMemory gpu_nodes(trie.nodes.size() * sizeof(Trie::Node));
        GpuMemory gpu_pairs(trie.pairs.size() * sizeof(uint32_t));
        GpuMemory gpu_faces(flat_faces.size());
        GpuMemory gpu_neighbors(dice.neighbors.size() * sizeof(uint32_t));
        GpuMemory gpu_edges(edges.size() * sizeof(Edge));
        cudaDeviceProp prop{};
        CUDA_CHECK(cudaGetDeviceProperties(&prop, 0));
        constexpr unsigned block_size = 128;
        const unsigned blocks = static_cast<unsigned>(
            std::min<uint64_t>(opt.simulations, uint64_t(prop.multiProcessorCount) * 8));
        // Set BOGGLE_CUDA_SHARDS=1 to recover the original single-counter
        // bottleneck, or 32/128/656 to benchmark varying degrees of sharding.
        uint32_t nshards = std::min<unsigned>(blocks ? blocks : 1, 128u);
        if (const char* setting = std::getenv("BOGGLE_CUDA_SHARDS")) {
            const uint64_t requested = parse_u64(setting, "BOGGLE_CUDA_SHARDS");
            if (requested == 0 || requested > (blocks ? blocks : 1))
                throw std::runtime_error("BOGGLE_CUDA_SHARDS must be between 1 and the number of blocks");
            nshards = static_cast<uint32_t>(requested);
        }
        GpuMemory gpu_counts(size_t(nwords) * nshards * sizeof(unsigned long long));
        GpuMemory gpu_totals(size_t(nwords) * sizeof(unsigned long long));

        CUDA_CHECK(cudaMemcpy(gpu_nodes.pointer, trie.nodes.data(),
                             trie.nodes.size() * sizeof(Trie::Node), cudaMemcpyHostToDevice));
        CUDA_CHECK(cudaMemcpy(gpu_pairs.pointer, trie.pairs.data(),
                             trie.pairs.size() * sizeof(uint32_t), cudaMemcpyHostToDevice));
        CUDA_CHECK(cudaMemcpy(gpu_faces.pointer, flat_faces.data(),
                             flat_faces.size(), cudaMemcpyHostToDevice));
        CUDA_CHECK(cudaMemcpy(gpu_neighbors.pointer, dice.neighbors.data(),
                             dice.neighbors.size() * sizeof(uint32_t), cudaMemcpyHostToDevice));
        CUDA_CHECK(cudaMemcpy(gpu_edges.pointer, edges.data(),
                             edges.size() * sizeof(Edge), cudaMemcpyHostToDevice));
        CUDA_CHECK(cudaMemset(gpu_counts.pointer, 0,
                              size_t(nwords) * nshards * sizeof(unsigned long long)));
        CUDA_CHECK(cudaMemset(gpu_totals.pointer, 0,
                              size_t(nwords) * sizeof(unsigned long long)));

        const size_t shared_bytes = ((size_t(nwords) + 31) / 32) * sizeof(uint32_t);
        const auto end_loading = std::chrono::steady_clock::now();

        cudaEvent_t event_start, event_end;
        CUDA_CHECK(cudaEventCreate(&event_start));
        CUDA_CHECK(cudaEventCreate(&event_end));
        float milliseconds = 0;
        if (blocks) {
            CUDA_CHECK(cudaEventRecord(event_start));
            boggle_kernel<<<blocks, block_size, shared_bytes>>>(
                gpu_nodes.as_const<Trie::Node>(), gpu_pairs.as_const<uint32_t>(),
                gpu_faces.as_const<uint8_t>(), gpu_neighbors.as_const<uint32_t>(),
                gpu_edges.as_const<Edge>(), static_cast<uint32_t>(edges.size()),
                n, nwords, nshards, opt.seed, opt.simulations,
                gpu_counts.as<unsigned long long>());
            CUDA_CHECK(cudaGetLastError());
            reduce_shards<<<(nwords + 255u) / 256u, 256>>>(
                gpu_counts.as_const<unsigned long long>(),
                gpu_totals.as<unsigned long long>(), nwords, nshards);
            CUDA_CHECK(cudaGetLastError());
            CUDA_CHECK(cudaEventRecord(event_end));
            CUDA_CHECK(cudaEventSynchronize(event_end));
            CUDA_CHECK(cudaEventElapsedTime(&milliseconds, event_start, event_end));
        }
        CUDA_CHECK(cudaEventDestroy(event_start));
        CUDA_CHECK(cudaEventDestroy(event_end));

        std::vector<unsigned long long> bfs_counts(nwords);
        CUDA_CHECK(cudaMemcpy(bfs_counts.data(), gpu_totals.pointer,
                              nwords * sizeof(unsigned long long), cudaMemcpyDeviceToHost));
        std::vector<uint64_t> totals(nwords);
        for (size_t i = 0; i < totals.size(); ++i)
            totals[i] = static_cast<uint64_t>(bfs_counts[trie.counter_ids[i]]);

        report_top(std::cout, trie, totals, opt.simulations, opt.top);
        if (!opt.csv.empty()) save_csv(opt.csv, trie, totals);
        const double seconds = double(milliseconds) / 1000.0;
        const double loading = std::chrono::duration<double>(end_loading - start_loading).count();
        std::cerr << "Dictionary: " << trie.words.size() << " words, " << trie.nodes.size()
                  << " trie nodes; setup " << loading << " s\n";
        std::cerr << "GPU: " << prop.name << ", " << blocks << " blocks x "
                  << block_size << " threads, " << shared_bytes << " shared bytes/block"
                  << ", " << nshards << " counter shard(s)\n";
        std::cerr << "Simulated " << opt.simulations << " boards on GPU in "
                  << seconds << " s (simulation + reduction kernels)";
        if (seconds > 0)
            std::cerr << " (" << double(opt.simulations) / seconds << " boards/s)";
        std::cerr << "\n";
        return 0;
    } catch (const std::exception& e) {
        std::cerr << "Error: " << e.what() << '\n';
        return 1;
    }
}
