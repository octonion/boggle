// Verifies the 4x4 king graph Hamiltonian-path swap exceptions.
// For a 16-letter word with 15 distinct tile symbols and exactly one
// repeated letter at positions i,j, uniqueness of the spelling follows
// if no two Hamilton paths can swap vertices at i,j while agreeing elsewhere.
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <unordered_set>
#include <vector>
using namespace std;
static uint16_t neighbors[16];
static vector<array<uint8_t,16>> paths;
static uint8_t current_path[16];
void dfs(int cell,int len,uint16_t used){
  current_path[len-1]=cell;
  if(len==16){array<uint8_t,16> a;copy(current_path,current_path+16,a.begin());paths.push_back(a);return;}
  auto possible=neighbors[cell]&~used;
  while(possible){int next=__builtin_ctz(possible);possible &= possible-1;
    dfs(next,len+1,used | (uint16_t(1)<<next));
  }
}
int main(){
  for(int i=0;i<16;i++)for(int j=0;j<16;j++)
    if(i!=j && max(abs(i/4-j/4),abs(i%4-j%4))==1)neighbors[i] |= (uint16_t(1)<<j);
  for(int i=0;i<16;i++)dfs(i,1,uint16_t(1)<<i);
  if(paths.size()!=343184)abort();
  cout<<"Number of 16-cell directed Hamilton paths: "<<paths.size()<<"\n";
  int count=0;
  for(int i=0;i<16;i++)for(int j=i+1;j<16;j++){
    unordered_set<uint64_t> seen;seen.reserve(paths.size()*2);
    bool found=false;
    for(const auto &p:paths){
      uint64_t code=0;
      for(int t=0;t<16;t++)if(t!=i&&t!=j)code=(code<<4)|p[t];
      if(!seen.insert(code).second){found=true;break;}
    }
    if(!found){cout<<"Impossible swap: ("<<i<<","<<j<<")\n";count++;}
  }
  cout<<"Forbidden pairs: "<<count<<"\n";
  return count==6?0:1;
}
