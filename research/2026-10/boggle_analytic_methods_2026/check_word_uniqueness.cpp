// Exhaustive word/dice feasibility and uniqueness classification for Boggle.
// 4x4/5x5 boards, words of 3..15 physical tiles; relies on the finite
// geometric witness certificate verified by verify_geometry.py.
// Usage: g++ -O3 -std=c++17 check_word_uniqueness.cpp -o check_words
//        ./check_words words.txt Boggle83.cub Boggle92.cub Big.cub Deluxe.cub
#include <algorithm>
#include <array>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>
using namespace std;

struct Feasibility {
  vector<string> dice;
  array<uint32_t,26> supports{};
  unordered_map<string,bool> cache;
  explicit Feasibility(const string& filename) {
    ifstream in(filename);if(!in) throw runtime_error("Cannot read "+filename);
    string x;while(in>>x) {
      if(x.size()!=6)throw runtime_error("Die must have 6 faces");
      dice.push_back(x);
    }
    if(dice.size()!=16 && dice.size()!=25)throw runtime_error("Need 16 or 25 dice");
    for(unsigned i=0;i<dice.size();i++)for(char c:dice[i]) {
      if(c<'a'||c>'z')throw runtime_error("Invalid dice character");
      supports[c-'a'] |= uint32_t(1)<<i;
    }
  }
  bool feasible(string tiles){
    if(tiles.size()>dice.size())return false;
    sort(tiles.begin(),tiles.end());
    auto it=cache.find(tiles);if(it!=cache.end())return it->second;
    vector<uint32_t> opts;
    for(char c:tiles)opts.push_back(supports[c-'a']);
    sort(opts.begin(),opts.end(),[](uint32_t a,uint32_t b){return __builtin_popcount(a)<__builtin_popcount(b);});
    vector<int> owner(dice.size(),-1);
    auto augment=[&](auto&& self,int k,uint32_t visited)->bool {
      uint32_t left=opts[k]&~visited;
      while(left){unsigned bit=left&-left;left-=bit;int j=__builtin_ctz(bit);
        if(owner[j]<0||self(self,owner[j],visited|bit)){owner[j]=k;return true;}
      }
      return false;
    };
    bool result=true;
    for(size_t i=0;i<opts.size();i++)if(!augment(augment,int(i),0)){result=false;break;}
    cache.emplace(move(tiles),result);
    return result;
  }
};

string tiles_of(string w){
  string t;
  for(size_t i=0;i<w.size();i++){
    char c=w[i];
    if(c<'a'||c>'z')return "";
    if(c=='q'){
      if(i+1>=w.size()||w[i+1]!='u')return "";
      ++i;
    }
    t+=c;
  }
  return t;
}

int main(int argc,char** argv){
  try {
    if(argc<3){cerr<<"Usage: check_words words.txt dice1.cub [dice2.cub ...]\n";return 2;}
    vector<string> words;ifstream in(argv[1]);if(!in)throw runtime_error("Cannot read word list");
    string w;while(in>>w)words.push_back(move(w));
    for(int d=2;d<argc;d++){
      Feasibility f(argv[d]);
      unsigned eligible=0,impossible=0,possible=0,nonunique=0,unresolved=0,repeated=0;
      vector<string> unresolved_examples;
      for(auto& word:words){
        string t=tiles_of(word);if(t.size()<3||t.size()>15)continue;
        ++eligible;
        if(!f.feasible(t)){++impossible;continue;}
        ++possible;
        string sorted=t;sort(sorted.begin(),sorted.end());
        if(adjacent_find(sorted.begin(),sorted.end())!=sorted.end()){
          ++nonunique;++repeated;continue; // Swap lemma and feasible word.
        }
        bool double_possible=false;
        for(char c:t)if(f.feasible(t+c)){double_possible=true;break;}
        if(double_possible) ++nonunique;
        else {
          ++unresolved;
          if(unresolved_examples.size()<12)unresolved_examples.push_back(word);
        }
      }
      cout<<argv[d]<<": eligible="<<eligible<<" feasible="<<possible
          <<" impossible="<<impossible<<" certified_can_occur_twice="<<nonunique
          <<" of_which_repeated_tiles="<<repeated<<" unique_candidates="<<unresolved
          <<" cache_entries="<<f.cache.size()<<"\n";
      for(auto& x:unresolved_examples)cout<<"  unique-candidate: "<<x<<"\n";
    }
  } catch(const exception& e){cerr<<"Error: "<<e.what()<<"\n";return 1;}
}
