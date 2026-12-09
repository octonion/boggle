// GPU prototype for octonion/boggle. CUDA 11+ / C++17.
// Compile: nvcc -O3 -std=c++17 -arch=sm_86 -o boggle_gpu boggle_gpu.cu
// Host smoke test: g++ -O2 -std=c++17 -DHOST_ONLY -x c++ boggle_gpu.cu -o boggle_hostcheck
#include <algorithm>
#include <array>
#include <chrono>
#include <cctype>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <limits>
#include <map>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>
#ifndef HOST_ONLY
#include <cuda_runtime.h>
#endif

constexpr uint32_t NONE = UINT32_MAX;
#ifdef HOST_ONLY
#define BOTH inline
#else
#define BOTH __host__ __device__ __forceinline__
#endif

BOTH uint64_t splitmix64(uint64_t x) {
    x += 0x9e3779b97f4a7c15ULL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return x ^ (x >> 31);
}

struct PCG32 {
    uint64_t state;
    BOTH explicit PCG32(uint64_t init) : state(init) {}
    BOTH uint32_t next() {
        uint64_t old = state;
        state = old * 6364136223846793005ULL + 1442695040888963407ULL;
        uint32_t x = uint32_t(((old >> 18u) ^ old) >> 27u);
        uint32_t rot = uint32_t(old >> 59u);
        return (x >> rot) | (x << ((0u - rot) & 31u));
    }
    BOTH uint32_t uniform(uint32_t bound) {
        uint32_t threshold = (0u - bound) % bound;
        for (;;) {
            uint32_t x = next();
            if (x >= threshold) return x % bound;
        }
    }
};

struct Options {
    std::string dice, dict, csv;
    uint64_t simulations = 10000, seed = 42, min_length = 3, top = 10;
    int workers = 8192, threads_per_block = 128, shards = 256, rounds = 32;
    int64_t dump_board = -1;
};

uint64_t parse_uint(const std::string& str, const std::string& key) {
    if (str.empty() || str[0] == '-') throw std::runtime_error("invalid " + key + ": " + str);
    size_t pos = 0;
    uint64_t val = std::stoull(str, &pos);
    if (pos != str.size()) throw std::runtime_error("invalid " + key + ": " + str);
    return val;
}

Options parse(int argc, char** argv) {
    if (argc < 3) {
        std::cerr << "Usage: " << argv[0] << " DICE.cub words.txt [--sims N] [--seed N]"
                     " [--min-length N] [--top N] [--csv PATH] [--workers N]"
                     " [--block N] [--shards N] [--rounds N] [--dump-board INDEX]\n";
        throw std::runtime_error("missing inputs");
    }
    Options opt;
    opt.dice = argv[1]; opt.dict = argv[2];
    for (int i = 3; i < argc; i++) {
        std::string key = argv[i];
        if (i+1 >= argc) throw std::runtime_error("missing value for " + key);
        std::string val = argv[++i];
        if (key == "--csv") opt.csv = val;
        else {
            uint64_t n = parse_uint(val,key);
            if (key=="--sims") opt.simulations=n;
            else if (key=="--seed") opt.seed=n;
            else if (key=="--min-length") opt.min_length=n;
            else if (key=="--top") opt.top=n;
            else if (key=="--workers") { if(n>INT32_MAX)throw std::runtime_error("too many workers");opt.workers=int(n); }
            else if (key=="--block") { if(n>INT32_MAX)throw std::runtime_error("block too large");opt.threads_per_block=int(n); }
            else if (key=="--shards") { if(n>INT32_MAX)throw std::runtime_error("too many shards");opt.shards=int(n); }
            else if (key=="--rounds") { if(n>INT32_MAX)throw std::runtime_error("too many rounds");opt.rounds=int(n); }
            else if (key=="--dump-board") { if(n>INT64_MAX) throw std::runtime_error("board index too large");opt.dump_board=int64_t(n); }
            else throw std::runtime_error("unknown option " + key);
        }
    }
    if (opt.workers<1 || opt.workers>65536 || opt.threads_per_block<32 || opt.threads_per_block>1024 || opt.threads_per_block%32 != 0 || opt.shards<1 || opt.shards>1024 || opt.rounds<1 || opt.rounds>16384 || opt.min_length==0 || opt.top==0)
        throw std::runtime_error("invalid worker/block/shard/round/min-length/top setting");
    if (!opt.csv.empty() && (opt.csv==opt.dice || opt.csv==opt.dict))
        throw std::runtime_error("CSV output may not overwrite inputs");
    return opt;
}

struct Dice {
    int n = 0, side = 0;
    std::array<uint8_t, 25*6> faces{};
    std::array<uint32_t,25> neighbors{};
    static Dice load(const std::string& path) {
        std::ifstream in(path);
        if (!in) throw std::runtime_error("cannot open dice " + path);
        Dice d;
        std::string line;
        while (in >> line) {
            if(d.n>=25 || line.size()!=6)throw std::runtime_error("invalid dice set");
            for(int k=0;k<6;k++) {
                if(line[k]<'a'||line[k]>'z')throw std::runtime_error("dice must be lowercase letters");
                d.faces[d.n*6+k] = uint8_t(line[k]-'a');
            }
            ++d.n;
        }
        if(d.n!=16 && d.n!=25)throw std::runtime_error("requires 16 or 25 dice");
        d.side = d.n==16?4:5;
        for(int i=0;i<d.n;i++) {
            int r=i/d.side, c=i%d.side;
            uint32_t mask=0;
            for(int dr=-1;dr<=1;dr++)for(int dc=-1;dc<=1;dc++) {
                if(!dr&&!dc)continue;
                int rr=r+dr,cc=c+dc;
                if(rr>=0 && rr<d.side && cc>=0 && cc<d.side)
                    mask |= 1u << (rr*d.side+cc);
            }
            d.neighbors[i]=mask;
        }
        return d;
    }
};

std::string tiles(const std::string& word) {
    std::string out;
    for(size_t i=0;i<word.size();++i) {
        unsigned char c = static_cast<unsigned char>(word[i]);
        if(c>='A' && c<='Z')c-= 'A'-'a';
        if(c<'a'||c>'z')return "";
        if(c=='q') {
            if(i+1==word.size())return "";
            auto next = static_cast<unsigned char>(word[i+1]);
            if(next!='u'&&next!='U')return "";
            i++;
        }
        out.push_back(char(c));
    }
    return out.size()<3?"":out;
}

struct TrieNode { uint32_t first_child, mask, terminal; };
struct Trie {
    std::vector<TrieNode> nodes;
    std::array<uint32_t,676> pairs{};
    std::vector<std::string> words; // alphabetical
    std::vector<uint32_t> word_to_counter; // alphabetical -> BFS terminal id
    struct BuildNode {std::array<uint32_t,26> child;uint32_t terminal=NONE;BuildNode(){child.fill(NONE);}};
    static Trie load(const std::string& path,uint64_t min_length) {
        std::ifstream in(path);
        if(!in)throw std::runtime_error("cannot open dictionary " + path);
        std::vector<std::pair<std::string,std::string>> entries;
        std::string word;
        while(in>>word){
            auto t=tiles(word);
            if(t.empty()||word.size()<min_length)continue;
            for(char& c:word)c=char(std::tolower(static_cast<unsigned char>(c)));
            entries.emplace_back(std::move(word),std::move(t));
        }
        std::sort(entries.begin(),entries.end());
        entries.erase(std::unique(entries.begin(),entries.end(),[](const auto& a,const auto& b){return a.first==b.first;}),entries.end());
        if(entries.size()>=NONE)throw std::runtime_error("dictionary too large");
        Trie result;
        std::vector<BuildNode> build(1);
        for(auto& entry:entries) {
            uint32_t v=0;
            for(char ch:entry.second){
                unsigned c=unsigned(ch-'a');
                auto child=build[v].child[c];
                if(child==NONE){
                    if(build.size()>=(1u<<27))throw std::runtime_error("trie too large");
                    child=uint32_t(build.size());build.emplace_back();build[v].child[c]=child;
                }
                v=child;
            }
            build[v].terminal=uint32_t(result.words.size());
            result.words.push_back(entry.first);
        }
        std::vector<uint32_t> order;
        order.reserve(build.size());order.push_back(0);
        for(size_t i=0;i<order.size();i++) {
            auto& child=build[order[i]].child;
            for(int c=0;c<26;c++)if(child[c]!=NONE)order.push_back(child[c]);
        }
        std::vector<uint32_t> renum(build.size());
        for(size_t i=0;i<order.size();i++)renum[order[i]]=uint32_t(i);
        result.nodes.reserve(build.size());result.word_to_counter.resize(result.words.size());
        uint32_t next_child=1,next_counter=0;
        for(uint32_t v:order) {
            auto& b=build[v];uint32_t mask=0;
            for(int c=0;c<26;c++) {
                if(b.child[c]!=NONE) {
                    if(renum[b.child[c]]!=next_child)throw std::runtime_error("BFS child ordering failure");
                    mask|=(1u<<c);next_child++;
                }
            }
            uint32_t term=NONE;
            if(b.terminal!=NONE){term=next_counter++;result.word_to_counter[b.terminal]=term;}
            result.nodes.push_back({next_child-__builtin_popcount(mask),mask,term});
        }
        for(int a=0;a<26;a++)for(int b=0;b<26;b++) {
            uint32_t at=build[0].child[a]==NONE?NONE:renum[build[0].child[a]];
            result.pairs[a*26+b]=at==NONE?NONE:result.child(at,b);
        }
        return result;
    }
    uint32_t child(uint32_t id,unsigned letter) const {
        const auto& n=nodes[id];uint32_t bit=1u<<letter;
        return n.mask&bit?n.first_child+__builtin_popcount(n.mask&(bit-1u)):NONE;
    }
};

BOTH void board_for_index(uint8_t* board,const uint8_t* die_faces,int n,uint64_t seed,uint64_t index) {
    PCG32 rng(splitmix64(seed ^ splitmix64(index)));
    uint8_t perm[25];
    for(int j=0;j<n;j++)perm[j]=uint8_t(j);
    for(int j=n-1;j>0;--j){
        unsigned k=rng.uniform(unsigned(j+1));uint8_t tmp=perm[j];perm[j]=perm[k];perm[k]=tmp;
    }
    for(int j=0;j<n;j++)board[j]=die_faces[int(perm[j])*6+int(rng.uniform(6))];
}

#ifdef HOST_ONLY
inline int __ffs(int x) { return __builtin_ffs(x); }
inline int __popc(uint32_t x) { return __builtin_popcount(x); }
inline unsigned long long atomicAdd(unsigned long long* p,unsigned long long amount) {
    auto before=*p;*p+=amount;return before;
}
#define SEARCH_BOTH inline
#else
#define SEARCH_BOTH __device__ __forceinline__
#endif

struct Frame {
    uint32_t used, possible, remaining_letters, remaining_matches, child, node;
    uint8_t square;
};

// One persistent thread owns a contiguous epoch-stamp array.  This keeps
// deduplication exact without per-board clearing or conflicting stamp updates.
// Counts are atomic only within a configurable shard, not globally.
SEARCH_BOTH void search_from_pair(
    uint32_t first_node, int second_square, uint32_t initial_used,
    const TrieNode* __restrict__ nodes,
    const uint32_t* __restrict__ neighbors,
    const uint32_t* __restrict__ letters,
    const uint32_t* __restrict__ neighbor_letters,
    uint16_t* __restrict__ seen, uint16_t epoch,
    unsigned long long* __restrict__ counters)
{
    Frame frames[25];
    int depth=0;
    frames[0]={initial_used,0u,0u,0u,NONE,first_node,uint8_t(second_square)};
    bool entering=true;
    while(depth>=0) {
        Frame& f=frames[depth];
        if(entering) {
            const TrieNode node=nodes[f.node];
            if(node.terminal!=NONE && seen[node.terminal]!=epoch){
                seen[node.terminal]=epoch;
                atomicAdd(counters+node.terminal,1ULL);
            }
            f.possible=neighbors[f.square] & ~f.used;
            f.remaining_letters=node.mask & neighbor_letters[f.square];
            f.remaining_matches=0;
            entering=false;
        }
        if(f.remaining_matches){
            int next=__ffs(int(f.remaining_matches))-1;
            f.remaining_matches &= f.remaining_matches-1;
            // At most 25 physical tiles and every deeper frame consumes one.
            ++depth;
            frames[depth]={f.used|(1u<<next),0,0,0,NONE,f.child,uint8_t(next)};
            entering=true;
        } else if(f.remaining_letters){
            int letter=__ffs(int(f.remaining_letters))-1;
            f.remaining_letters &= f.remaining_letters-1;
            uint32_t positions=f.possible & letters[letter];
            if(!positions)continue;
            const TrieNode node=nodes[f.node];
            f.child=node.first_child + __popc(node.mask & ((1u<<letter)-1u));
            f.remaining_matches=positions;
        } else {
            --depth;
        }
    }
}

#ifndef HOST_ONLY
inline void cuda_check(cudaError_t result,const char* expr) {
    if(result!=cudaSuccess)throw std::runtime_error(std::string(expr)+": "+cudaGetErrorString(result));
}
#define CUDA_CALL(X) cuda_check((X),#X)

__global__ void gpu_boggle(
    const uint8_t* __restrict__ dice_faces,int dice_count,
    const uint32_t* __restrict__ neighbors,
    const TrieNode* __restrict__ nodes,
    const uint32_t* __restrict__ pairs,
    uint32_t word_count, uint16_t* __restrict__ stamps,
    uint16_t* __restrict__ epochs,
    unsigned long long* __restrict__ shard_counts,
    uint64_t seed, uint64_t simulations, int workers, int shards,
    uint64_t first_round, int rounds)
{
    int worker=int(blockIdx.x*blockDim.x+threadIdx.x);
    if(worker>=workers)return;
    uint16_t* seen=stamps + size_t(worker)*word_count;
    unsigned long long* counts=shard_counts + size_t(worker%shards)*word_count;
    uint16_t epoch=epochs[worker];
    uint8_t board[25];
    uint32_t letters[26], neighborhood_letters[25];
    for(uint64_t round=first_round;round<first_round+uint64_t(rounds);++round) {
        uint64_t index=round*uint64_t(workers)+uint64_t(worker);
        if(index>=simulations)break;
        ++epoch;
        if(epoch==0){
            for(uint32_t j=0;j<word_count;j++)seen[j]=0;
            epoch=1;
        }
        board_for_index(board,dice_faces,dice_count,seed,index);
        for(int c=0;c<26;c++)letters[c]=0;
        for(int j=0;j<dice_count;j++)letters[board[j]] |= 1u<<j;
        for(int j=0;j<dice_count;j++){
            uint32_t p=neighbors[j],lm=0;
            while(p){int k=__ffs(int(p))-1;p&=p-1;lm|=1u<<board[k];}
            neighborhood_letters[j]=lm;
        }
        for(int j=0;j<dice_count;j++){
            uint32_t adjacent=neighbors[j];
            const uint32_t* two=pairs+26*board[j];
            while(adjacent){
                int k=__ffs(int(adjacent))-1;adjacent&=adjacent-1;
                uint32_t node=two[board[k]];
                if(node!=NONE)search_from_pair(node,k,(1u<<j)|(1u<<k),
                    nodes,neighbors,letters,neighborhood_letters,seen,epoch,counts);
            }
        }
    }
    epochs[worker]=epoch;
}

__global__ void reduce_counts(const unsigned long long* __restrict__ shards,
    unsigned long long* __restrict__ out, int nwords, int nshards)
{
    int i=int(blockIdx.x*blockDim.x+threadIdx.x);
    if(i>=nwords)return;
    unsigned long long total=0;
    for(int k=0;k<nshards;k++)total+=shards[size_t(k)*nwords+i];
    out[i]=total;
}

template<typename T> class DeviceArray {
public:
    T* ptr=nullptr;
    size_t n=0;
    DeviceArray()=default;
    DeviceArray(const DeviceArray&)=delete;
    DeviceArray& operator=(const DeviceArray&)=delete;
    explicit DeviceArray(size_t count):n(count){CUDA_CALL(cudaMalloc((void**)&ptr,count*sizeof(T)));}
    ~DeviceArray(){if(ptr)cudaFree(ptr);}
    void zero(){CUDA_CALL(cudaMemset(ptr,0,n*sizeof(T)));}
    void from_host(const T* host){CUDA_CALL(cudaMemcpy(ptr,host,n*sizeof(T),cudaMemcpyHostToDevice));}
    void to_host(T* host){CUDA_CALL(cudaMemcpy(host,ptr,n*sizeof(T),cudaMemcpyDeviceToHost));}
};

std::vector<uint64_t> run_gpu(const Options& o,const Dice& dice,const Trie& trie){
    int count=0; CUDA_CALL(cudaGetDeviceCount(&count));
    if(count==0)throw std::runtime_error("No CUDA device found");
    cudaDeviceProp prop{};CUDA_CALL(cudaGetDeviceProperties(&prop,0));
    std::cerr << "CUDA device: " << prop.name << " (SM " << prop.major << '.' << prop.minor << ")\n";
    size_t n=trie.words.size();
    if(n==0)return {};
    if(n>UINT32_MAX)throw std::runtime_error("too many words for GPU");
    auto bytes=(uint64_t(o.workers)*n*sizeof(uint16_t) +
                uint64_t(o.shards)*n*sizeof(unsigned long long));
    size_t free_memory=0,total_memory=0;
    CUDA_CALL(cudaMemGetInfo(&free_memory,&total_memory));
    std::cerr << "GPU state allocation estimate: " << std::fixed << std::setprecision(2)
              << (double(bytes)/1073741824.) << " GiB (device free "
              << double(free_memory)/1073741824. << " GiB)\n";
    if(bytes > uint64_t(free_memory)*8/10)
        throw std::runtime_error("Not enough free VRAM; try --workers 2048 or --shards 64");
    DeviceArray<uint8_t> d_dice(25*6);
    DeviceArray<uint32_t> d_neighbor(25),d_pairs(676);
    DeviceArray<TrieNode> d_nodes(trie.nodes.size());
    DeviceArray<uint16_t> d_stamps(size_t(o.workers)*n),d_epochs(o.workers);
    DeviceArray<unsigned long long> d_shards(size_t(o.shards)*n), d_total(n);
    d_dice.from_host(dice.faces.data());
    d_neighbor.from_host(dice.neighbors.data());
    d_pairs.from_host(trie.pairs.data());
    d_nodes.from_host(trie.nodes.data());
    d_stamps.zero();d_epochs.zero();d_shards.zero();
    cudaEvent_t start=nullptr,stop=nullptr;
    CUDA_CALL(cudaEventCreate(&start));CUDA_CALL(cudaEventCreate(&stop));
    CUDA_CALL(cudaEventRecord(start));
    uint64_t total_rounds = o.simulations / uint64_t(o.workers) +
                           (o.simulations % uint64_t(o.workers) != 0);
    int launches=0;
    for(uint64_t r=0;r<total_rounds;r+=uint64_t(o.rounds)){
        gpu_boggle<<<(o.workers+o.threads_per_block-1)/o.threads_per_block,o.threads_per_block>>>(
            d_dice.ptr,dice.n,d_neighbor.ptr,d_nodes.ptr,d_pairs.ptr,uint32_t(n),
            d_stamps.ptr,d_epochs.ptr,d_shards.ptr,o.seed,o.simulations,o.workers,
            o.shards,r,o.rounds);
        CUDA_CALL(cudaGetLastError());
        ++launches;
    }
    reduce_counts<<<int((n+255)/256),256>>>(d_shards.ptr,d_total.ptr,int(n),o.shards);
    CUDA_CALL(cudaGetLastError());
    CUDA_CALL(cudaEventRecord(stop));
    CUDA_CALL(cudaEventSynchronize(stop));
    float milliseconds=0;CUDA_CALL(cudaEventElapsedTime(&milliseconds,start,stop));
    CUDA_CALL(cudaEventDestroy(start));CUDA_CALL(cudaEventDestroy(stop));
    float seconds=milliseconds/1000.0f;
    std::cerr << "GPU searched " << o.simulations << " boards and reduced counts in " << seconds
              << " s (" << (seconds>0?double(o.simulations)/seconds:0) << " boards/s; "
              << launches << " solve launches, GPU event time excludes allocations and initialization)\n";
    std::vector<unsigned long long> bfs(n);
    d_total.to_host(bfs.data());
    std::vector<uint64_t> result(n);
    for(size_t i=0;i<n;i++)result[i]=uint64_t(bfs[trie.word_to_counter[i]]);
    return result;
}
#else
// Host emulation uses the *same DFS* as the device kernel, useful when nvcc
// is unavailable and for independent reference tests. It is not a GPU test.
std::vector<uint64_t> run_cpu_emulation(const Options& o,const Dice& dice,const Trie& trie) {
    const size_t n=trie.words.size();
    const int workers=std::min<uint64_t>(o.workers,std::max<uint64_t>(1,o.simulations));
    if(uint64_t(workers)*n > 100000000ULL)
        throw std::runtime_error("HOST_ONLY: set --workers 1 or 2 for this test");
    std::vector<uint16_t> stamps(size_t(workers)*n,0);
    std::vector<unsigned long long> shards(size_t(o.shards)*n,0);
    for(int worker=0;worker<workers;worker++) {
        uint16_t epoch=0;
        uint16_t* seen=stamps.data()+size_t(worker)*n;
        auto* counter=shards.data()+size_t(worker%o.shards)*n;
        for(uint64_t index=uint64_t(worker);index<o.simulations;index+=uint64_t(workers)) {
            if(++epoch==0){std::fill(seen,seen+n,0);epoch=1;}
            uint8_t board[25];uint32_t letters[26]={};uint32_t neighborhood_letters[25]={};
            board_for_index(board,dice.faces.data(),dice.n,o.seed,index);
            for(int j=0;j<dice.n;j++)letters[board[j]]|=1u<<j;
            for(int j=0;j<dice.n;j++) {
                uint32_t p=dice.neighbors[j],mask=0;
                while(p){int k=__ffs(int(p))-1;p&=p-1;mask|=1u<<board[k];}
                neighborhood_letters[j]=mask;
            }
            for(int j=0;j<dice.n;j++) {
                uint32_t adjacent=dice.neighbors[j];
                const uint32_t* two=trie.pairs.data()+26*board[j];
                while(adjacent){
                    int k=__ffs(int(adjacent))-1;adjacent&=adjacent-1;
                    uint32_t node=two[board[k]];
                    if(node!=NONE)search_from_pair(node,k,(1u<<j)|(1u<<k),
                        trie.nodes.data(),dice.neighbors.data(),letters,neighborhood_letters,
                        seen,epoch,counter);
                }
            }
        }
    }
    std::vector<uint64_t> counts(n,0);
    for(size_t i=0;i<n;i++)for(int k=0;k<o.shards;k++)
        counts[i]+=shards[size_t(k)*n+trie.word_to_counter[i]];
    return counts;
}
#endif

void emit(const Options& o,const Trie& trie,const std::vector<uint64_t>& counts){
    std::map<size_t,std::vector<size_t>> groups;
    for(size_t i=0;i<trie.words.size();++i){
        if(counts[i])groups[trie.words[i].size()].push_back(i);
    }
    if(groups.empty())std::cout<<"No words found.\n";
    for(auto& kv:groups){
        auto& ids=kv.second;
        const auto cmp=[&](size_t a,size_t b){return counts[a]==counts[b] ? trie.words[a]<trie.words[b] : counts[a]>counts[b];};
        size_t top=size_t(std::min<uint64_t>(o.top,ids.size()));
        std::partial_sort(ids.begin(),ids.begin()+top,ids.end(),cmp);
        std::cout<<"Length "<<kv.first<<" ("<<ids.size()
                 <<(ids.size()==1?" word found):\n":" words found):\n");
        for(size_t j=0;j<top;j++){
            size_t id=ids[j];
            std::cout<<"  "<<trie.words[id]<<'\t'<<counts[id]<<"\t("
                     <<std::fixed<<std::setprecision(4)
                     <<100.0*double(counts[id])/double(o.simulations)<<"%)\n";
        }
        std::cout<<'\n';
    }
    if(!o.csv.empty()){
        std::ofstream f(o.csv);
        if(!f)throw std::runtime_error("cannot write "+o.csv);
        f<<"word,frequency\n";
        for(size_t i=0;i<counts.size();i++)if(counts[i])f<<trie.words[i]<<","<<counts[i]<<"\n";
        if(!f)throw std::runtime_error("CSV write failed");
    }
}

int main(int argc,char** argv){
    try{
        Options o=parse(argc,argv);
        auto start=std::chrono::steady_clock::now();
        Dice dice=Dice::load(o.dice);
        Trie trie=Trie::load(o.dict,o.min_length);
        double load=std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count();
        std::cerr<<"Dictionary: "<<trie.words.size()<<" words, "<<trie.nodes.size()
                 <<" trie nodes; load "<<load<<" s\n";
        if(o.dump_board>=0){
            uint8_t board[25];board_for_index(board,dice.faces.data(),dice.n,o.seed,uint64_t(o.dump_board));
            for(int i=0;i<dice.n;i++){
                if(i)std::cout<<' ';
                std::cout<<char('a'+board[i]);
            }
            std::cout<<'\n';return 0;
        }
#ifdef HOST_ONLY
        auto totals=run_cpu_emulation(o,dice,trie);
        emit(o,trie,totals);
#else
        auto totals=run_gpu(o,dice,trie);
        emit(o,trie,totals);
#endif
        return 0;
    }catch(const std::exception& e){std::cerr<<"Error: "<<e.what()<<'\n';return 1;}
}
