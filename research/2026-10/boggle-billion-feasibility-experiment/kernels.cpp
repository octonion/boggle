// Experimental standalone harness. Not a replacement for repository program.
// Extracted search strategies, common random boards and dictionary for A/B tests.
#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <numeric>
#include <stdexcept>
#include <string>
#include <vector>
using U=uint32_t; using V=uint64_t;
constexpr U none=~U(0);
V mix(V x) {x+=0x9e3779b97f4a7c15ULL;x=(x^(x>>30))*0xbf58476d1ce4e5b9ULL;x=(x^(x>>27))*0x94d049bb133111ebULL;return x^(x>>31);}
struct Rng{ V state; explicit Rng(V seed):state(seed){} U next(){V old=state;state=old*6364136223846793005ULL+1442695040888963407ULL;U x=U(((old>>18)^old)>>27),r=U(old>>59);return(x>>r)|(x<<((-r)&31));} U uniform(U bound){U t=(0u-bound)%bound;for(;;){U x=next();if(x>=t)return x%bound;}}};
struct Trie {
 struct Build {std::array<U,26> children;U word=none;Build(){children.fill(none);}};
 struct Node{U first,mask,word;};
 std::vector<Node> nodes; std::vector<std::string> words; std::vector<U> counter_ids;
 std::array<U,26> root;std::array<U,676> pairs;
 explicit Trie(std::string name){
  std::ifstream in(name);if(!in)throw std::runtime_error("dictionary");
  std::vector<std::pair<std::string,std::string>> entries;std::string w;
  while(in>>w){std::string tiles;bool good=true;for(size_t i=0;i<w.size();++i){char c=w[i];if(c<'a'||c>'z'){good=false;break;}tiles+=c;if(c=='q'){if(i+1==w.size()||w[i+1]!='u'){good=false;break;}++i;}}if(good&&tiles.size()>=3)entries.push_back({w,tiles});}
  std::sort(entries.begin(),entries.end());entries.erase(std::unique(entries.begin(),entries.end()),entries.end());
  std::vector<Build>b(1);for(auto &entry:entries){U v=0;for(char c:entry.second){U child=b[v].children[c-'a'];if(child==none){child=b.size();b.emplace_back();b[v].children[c-'a']=child;}v=child;}b[v].word=words.size();words.push_back(entry.first);}
  std::vector<U>order{0};order.reserve(b.size());for(size_t j=0;j<order.size();++j)for(U c:b[order[j]].children)if(c!=none)order.push_back(c);
  std::vector<U> renum(b.size());for(U i=0;i<order.size();++i)renum[order[i]]=i;
  counter_ids.resize(words.size());U next_word=0,next_child=1;
  for(U v:order){U first=next_child, mask=0,word=none;if(b[v].word!=none){word=next_word++;counter_ids[b[v].word]=word;}for(U l=0;l<26;++l)if(b[v].children[l]!=none){if(renum[b[v].children[l]]!=next_child++)throw std::runtime_error("BFS");mask|=1u<<l;}nodes.push_back({first,mask,word});}
  for(U c=0;c<26;++c)root[c]=b[0].children[c]==none?none:renum[b[0].children[c]];
  for(U a=0;a<26;++a)for(U c=0;c<26;++c)pairs[a*26+c]=root[a]==none?none:child(root[a],c);
 }
 U child(U v,U c)const{auto n=nodes[v];return(n.mask&(1u<<c))?n.first+__builtin_popcount(n.mask&((1u<<c)-1)):none;}
};
struct Board {
 std::array<std::array<uint8_t,6>,16>dice;
 std::array<U,16>neighbors;std::array<uint8_t,16>letters;
 U positions[26]{},neighbor_letters[16]{},present=0;unsigned letter_count[26]{};
 Board(){std::vector<std::string> d={"aaciot","abilty","abjmoq","acdemp","acelrs","adenvz","ahmors","bfiorx","denosw","dknotu","eefhiy","egintv","egkluy","ehinps","elpstu","gilruw"};
 for(U j=0;j<16;++j){for(U k=0;k<6;++k)dice[j][k]=d[j][k]-'a';neighbors[j]=0;for(U k=0;k<16;++k)if(j!=k&&std::abs(int(j/4)-int(k/4))<=1&&std::abs(int(j%4)-int(k%4))<=1)neighbors[j]|=1u<<k;}}
 template<unsigned s>static U adjacent_letters(const U *b){constexpr U r=s/4,c=s%4;U m=0;if constexpr(r>0){if constexpr(c>0)m|=b[s-5];m|=b[s-4];if constexpr(c<3)m|=b[s-3];}if constexpr(c>0)m|=b[s-1];if constexpr(c<3)m|=b[s+1];if constexpr(r<3){if constexpr(c>0)m|=b[s+3];m|=b[s+4];if constexpr(c<3)m|=b[s+5];}return m;}
 template<size_t...I>void prepare(U*b,std::index_sequence<I...>){((neighbor_letters[I]=adjacent_letters<I>(b)),...);}
 void generate(V i,V seed){Rng rng(mix(seed^mix(i)));std::array<uint8_t,16>p;std::iota(p.begin(),p.end(),0);for(U j=15;j>0;--j)std::swap(p[j],p[rng.uniform(j+1)]);std::fill(positions,positions+26,0);U bits[16];present=0;for(U j=0;j<16;++j){letters[j]=dice[p[j]][rng.uniform(6)];positions[letters[j]]|=1u<<j;bits[j]=1u<<letters[j];present|=bits[j];}prepare(bits,std::make_index_sequence<16>{});}
 static U adjacent(U x){U hleft=(x&0xeeeeu)>>1,hright=(x&0x7777u)<<1,h=x|hleft|hright;return ((h<<4)|(h>>4)|hleft|hright)&65535;}
};
struct Solver{
 const Trie&t;Board b;std::vector<V>counts;std::vector<U>seen;U epoch=0;uint8_t path[32]{};U used_letters=0;unsigned mult[26]{};
 V states=0,validation_calls=0,validation_steps=0;
 Solver(const Trie &t):t(t),counts(t.words.size()),seen(t.words.size()){}
 static unsigned pc(U x){x=x-((x>>1)&0x55555555u);x=(x&0x33333333u)+((x>>2)&0x33333333u);x=(x+(x>>4))&0x0f0f0f0fu;return(x*0x01010101u)>>24;}
 void dfs(U square,U v,U used){
#ifdef PROFILE
 ++states;
#endif
 U word=t.nodes[v].word;if(word!=none&&seen[word]!=epoch){seen[word]=epoch;++counts[word];}
 U possible=b.neighbors[square]&~used;auto &n=t.nodes[v];U children=n.mask&b.neighbor_letters[square];
 while(children){U letter=__builtin_ctz(children);children&=children-1;U matching=possible&b.positions[letter];if(!matching)continue;U child=n.first+pc(n.mask&((1u<<letter)-1));while(matching){U ns=__builtin_ctz(matching);matching&=matching-1;dfs(ns,child,used|(1u<<ns));}}
 }
 void exact_board(){for(U j=0;j<16;++j){U adj=b.neighbors[j];const U*p=t.pairs.data()+26*b.letters[j];while(adj){U k=__builtin_ctz(adj);adj&=adj-1;U child=p[b.letters[k]];if(child!=none)dfs(k,child,(1u<<j)|(1u<<k));}}}
 bool check_rec(unsigned k,unsigned depth,U square,U used){
#ifdef PROFILE
 ++validation_steps;
#endif
 if(k==depth)return true;
 U possible=b.positions[path[k]]&b.neighbors[square]&~used;while(possible){U j=__builtin_ctz(possible);possible&=possible-1;if(check_rec(k+1,depth,j,used|(1u<<j)))return true;}return false;}
 bool check(unsigned depth){
#ifdef PROFILE
 ++validation_calls;
#endif
 U starts=b.positions[path[0]];while(starts){U j=__builtin_ctz(starts);starts&=starts-1;if(check_rec(1,depth,j,1u<<j))return true;}return false;}
 void relaxed(U v,U endpoints,U lettertypes,bool repeats,unsigned depth){
#ifdef PROFILE
 ++states;
#endif
 const auto &n=t.nodes[v];if(n.word!=none&&(!repeats||check(depth)))++counts[n.word];
 if(depth==16)return;
 U adj=Board::adjacent(endpoints);U children=n.mask&b.present;
 while(children){U letter=__builtin_ctz(children);children&=children-1;U ep=adj&b.positions[letter];if(!ep||mult[letter]>=b.letter_count[letter])continue;
 U child=n.first+pc(n.mask&((1u<<letter)-1));path[depth]=letter;++mult[letter];relaxed(child,ep,lettertypes|(1u<<letter),repeats||((lettertypes>>letter)&1),depth+1);--mult[letter];}
 }
 void relaxed_board(){for(U l=0;l<26;++l)b.letter_count[l]=__builtin_popcount(b.positions[l]);U starts=t.nodes[0].mask&b.present;while(starts){U c=__builtin_ctz(starts);starts&=starts-1;path[0]=c;++mult[c];relaxed(t.root[c],b.positions[c],1u<<c,false,1);--mult[c];}}
};
int main(int argc,char**argv){try{if(argc<4)throw std::runtime_error("kernels DICTIONARY MODE SIMS [SEED]");Trie t(argv[1]);Solver s(t);std::string mode=argv[2];V N=std::stoull(argv[3]),seed=argc>4?std::stoull(argv[4]):42,checksum=0;auto start=std::chrono::steady_clock::now();for(V i=0;i<N;++i){s.b.generate(i,seed);if(++s.epoch==0){std::fill(s.seen.begin(),s.seen.end(),0);s.epoch=1;}if(mode=="dfs")s.exact_board();else if(mode=="relaxed")s.relaxed_board();else if(mode=="generate"){for(auto x:s.b.neighbor_letters)checksum+=x;}else throw std::runtime_error("bad mode");}double secs=std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count();for(size_t i=0;i<t.words.size();++i)if(s.counts[t.counter_ids[i]])std::cout<<t.words[i]<<','<<s.counts[t.counter_ids[i]]<<'\n';std::cerr<<"mode="<<mode<<" words="<<t.words.size()<<" nodes="<<t.nodes.size()<<" seconds="<<secs<<" boards_per_sec="<<N/secs<<" checksum="<<checksum<<" states="<<s.states<<" checks="<<s.validation_calls<<" check_steps="<<s.validation_steps<<'\n';}catch(std::exception&e){std::cerr<<e.what()<<'\n';return 1;}}
