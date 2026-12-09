// Exact expected count of spelling paths for each word in a dictionary.
// Usage: g++ -O3 -std=c++17 -o batch_first_moments batch_first_moments.cpp
//        ./batch_first_moments WORDS.txt Boggle83.cub results.csv
// No third-party libraries. Supports exact 4x4 first moments; 5x5 support
// can use --path-counts FILE (length,number_of_ordered_self_avoiding_paths).
#include <algorithm>
#include <array>
#include <cctype>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <limits>
#include <map>
#include <numeric>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>
using U128 = unsigned __int128;
static const std::array<uint64_t, 17> PATHS4 = {
  0,16,84,408,1764,6712,22672,68272,183472,436984,905776,
  1594648,2310264,2644520,2250192,1260672,343184
};

static std::string str128(U128 n) {
  if (!n) return "0";
  std::string a;
  while (n) { a.push_back(char('0' + n % 10)); n /= 10; }
  std::reverse(a.begin(),a.end());
  return a;
}
static U128 gcd128(U128 a,U128 b) {
  while (b) { U128 r=a%b;a=b;b=r; }
  return a;
}
static long double float128(U128 n) {
  return static_cast<long double>(n);
}
static std::string tiles(std::string word) {
  std::string result;
  for (size_t i=0;i<word.size();++i) {
    unsigned char ch=static_cast<unsigned char>(word[i]);
    char c=static_cast<char>(std::tolower(ch));
    if (c<'a'||c>'z') return "";
    if (c=='q') {
      if (i+1>=word.size() || std::tolower(static_cast<unsigned char>(word[i+1]))!='u') return "";
      ++i;
    }
    result.push_back(c);
  }
  return result;
}
struct Rational {
  U128 numerator=0,denominator=1;
  double estimate() const { return static_cast<double>(float128(numerator)/float128(denominator)); }
};
struct Calculator {
  std::vector<std::array<uint8_t,26>> dice;
  std::vector<uint64_t> paths;
  std::unordered_map<std::string,Rational> memo;
  explicit Calculator(const std::string& dicefile,const std::string& pathfile) {
    std::ifstream in(dicefile); if (!in) throw std::runtime_error("Unable to read dice: "+dicefile);
    std::string die;
    while (in>>die) {
      if(die.size()!=6) throw std::runtime_error("Dice must have six faces");
      std::array<uint8_t,26> d{};
      for (unsigned char c:die) {
        if(c<'a'||c>'z') throw std::runtime_error("Dice faces must be a-z");
        ++d[c-'a'];
      }
      dice.push_back(d);
    }
    if(dice.size()!=16 && dice.size()!=25) throw std::runtime_error("Expected 16 or 25 dice");
    paths.assign(dice.size()+1,0);
    if (dice.size()==16) {
      std::copy(PATHS4.begin(),PATHS4.end(),paths.begin());
    } else {
      if(pathfile.empty()) throw std::runtime_error(
        "5x5 requires exact path counts: supply --path-counts FILE");
      std::ifstream p(pathfile); if(!p) throw std::runtime_error("Cannot read path counts");
      unsigned k;uint64_t count;
      while(p>>k>>count) {if(k>=paths.size())throw std::runtime_error("Invalid length in path file");paths[k]=count;}
    }
  }
  Rational first_moment(const std::string& tile_string) {
    const unsigned k=tile_string.size(),m=dice.size();
    if(k<3||k>m) return {};
    if(paths[k]==0) throw std::runtime_error("Missing exact path count at tile length " + std::to_string(k));
    std::string key=tile_string;
    std::sort(key.begin(),key.end());
    auto it=memo.find(key); if(it!=memo.end())return it->second;
    std::vector<unsigned> letter,required;
    for(char c:key) {
      if(letter.empty()||letter.back()!=unsigned(c-'a')) {
        letter.push_back(c-'a'); required.push_back(1);
      } else ++required.back();
    }
    // Mixed radix: every next term increases state index. Processing in
    // descending order means each physical die contributes at most one tile.
    std::vector<size_t> stride(letter.size(),1);
    size_t nstates=1;
    for(size_t j=0;j<letter.size();j++) {
      stride[j]=nstates;
      nstates*=required[j]+1;
    }
    if(nstates>1000000) throw std::runtime_error("Word needs too many coefficient states");
    std::vector<U128> dp(nstates);
    dp[0]=1;
    std::vector<std::vector<uint32_t>> active(k+1);
    active[0].push_back(0);
    for(unsigned nd=0;nd<m;nd++) {
      const auto& die=dice[nd];
      // High degrees first: new terms use one die and are not read until
      // the next die. Only visit coefficient states ever reached, not all
      // 2^k potential subsets.
      for(int degree=int(std::min(nd,k-1));degree>=0;--degree) {
        for (uint32_t state:active[degree]) {
          U128 value=dp[state];
          for(size_t j=0;j<letter.size();j++) {
            if(!die[letter[j]] || ((state/stride[j]) % (required[j]+1))>=required[j])continue;
            uint32_t target=state+stride[j];
            if(dp[target]==0) active[degree+1].push_back(target);
            dp[target]+=value*die[letter[j]];
          }
        }
      }
    }
    U128 favorable=dp.back();
    for(auto c:required)for(unsigned i=2;i<=c;i++) favorable*=i;
    U128 den=1;
    for(unsigned i=0;i<k;i++)den*=U128(m-i)*6;
    U128 num=favorable*paths[k];
    if(!num) { memo.emplace(key,Rational{});return {}; }
    U128 g=gcd128(num,den);
    Rational result{num/g,den/g};
    memo.emplace(std::move(key),result);
    return result;
  }
};
int main(int argc,char**argv) {
  try {
    if(argc!=4 && argc!=6)throw std::runtime_error(
      "Usage: batch_first_moments WORDS.txt DICE.cub OUT.csv [--path-counts FILE]");
    const std::string extra=(argc==6 && std::string(argv[4])=="--path-counts")?argv[5]:"";
    if(argc==6&&extra.empty())throw std::runtime_error("Unknown option");
    Calculator calculator(argv[2],extra);
    std::ifstream in(argv[1]);if(!in)throw std::runtime_error("Cannot read dictionary");
    std::ofstream out(argv[3]);if(!out)throw std::runtime_error("Cannot write CSV");
    out << "word,tiles,expected_paths,occurrence_upper_bound,exact_numerator,exact_denominator\n";
    std::string w;
    uint64_t n=0, impossible=0,eligible=0;
    while(in>>w) {
      auto t=tiles(w);
      if(t.size()<3||t.size()>calculator.dice.size()) continue;
      std::transform(w.begin(),w.end(),w.begin(),[](unsigned char c){return char(std::tolower(c));});
      Rational q=calculator.first_moment(t);
      ++eligible;
      if(!q.numerator)++impossible;
      out << w << ',' << t.size() << ',' << std::setprecision(17) << q.estimate() << ','
          << std::min(1.0,q.estimate()) << ',' << str128(q.numerator) << ',' << str128(q.denominator) << '\n';
      ++n;
    }
    out.close();if(!out)throw std::runtime_error("Error writing CSV");
    std::cerr << "Wrote "<<n<<" words, "<<impossible<<" impossible, "
              <<calculator.memo.size()<<" unique tile multisets.\n";
  } catch(const std::exception& e) {
    std::cerr<<"Error: "<<e.what()<<'\n';return 1;
  }
}
