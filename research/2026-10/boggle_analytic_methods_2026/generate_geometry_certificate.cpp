// Generates a finite certificate for the Boggle 4x4 king graph:
// for every 0<=i<j<15, there are two 15-cell self-avoiding paths
// on the SAME cells that agree except at positions i and j (swapped),
// and for every 0<=i<15, two 15-cell paths agreeing except at i.
// Compile g++ -O3 -std=c++17 generate_geometry_certificate.cpp -o gen
// ./gen > geometry_certificate.tsv
#include <bits/stdc++.h>
using namespace std;
static uint16_t neighbors[16];
static vector<array<uint8_t,15>> paths;
static uint8_t current_path[15];
void dfs(int cell,int length,uint16_t used){
  current_path[length-1]=cell;
  if(length==15){array<uint8_t,15> p;copy(current_path,current_path+15,p.begin());paths.push_back(p);return;}
  uint16_t next=neighbors[cell]&~used;
  while(next){unsigned j=__builtin_ctz(next);next &= next-1;dfs(j,length+1,used|(1u<<j));}
}
string packpath(const array<uint8_t,15>& a){string s;for(auto i:a)s+="0123456789abcdef"[i];return s;}
int main(){
  for(int i=0;i<16;i++)for(int j=0;j<16;j++)if(i!=j&&max(abs(i/4-j/4),abs(i%4-j%4))==1)neighbors[i]|=1u<<j;
  for(int i=0;i<16;i++)dfs(i,1,1u<<i);
  cerr<<"Enumerated "<<paths.size()<<" ordered paths of length 15\n";
  if(paths.size()!=1260672)abort();
  cout<<"# operation\ti\tj\tpath1\tpath2\n";
  for(int i=0;i<15;i++){
    unordered_map<uint64_t,int> lookup;lookup.reserve(1300000);
    bool found=false;
    for(int v=0;v<(int)paths.size();v++){
      auto &p=paths[v];uint64_t key=0;
      for(int t=0;t<15;t++)if(t!=i)key=(key<<4)|p[t];
      auto [it,inserted]=lookup.emplace(key,v);
      if(!inserted&&paths[it->second][i]!=p[i]){
        cout<<"A\t"<<i<<"\t-\t"<<packpath(paths[it->second])<<"\t"<<packpath(p)<<"\n";
        found=true;break;
      }
    }
    if(!found)abort();
  }
  for(int i=0;i<15;i++)for(int j=i+1;j<15;j++){
    unordered_map<uint64_t,int> lookup;lookup.reserve(1300000);
    bool found=false;
    for(int v=0;v<(int)paths.size();v++){
      auto &p=paths[v];uint64_t key=0;unsigned mask=0;
      for(int t=0;t<15;t++){mask |= 1u<<p[t]; if(t!=i&&t!=j)key=(key<<4)|p[t];}
      unsigned absent=__builtin_ctz((~mask)&65535u);
      key=(key<<4)|absent;
      auto [it,inserted]=lookup.emplace(key,v);
      if(!inserted&&paths[it->second][i]!=p[i]){
        cout<<"S\t"<<i<<"\t"<<j<<"\t"<<packpath(paths[it->second])<<"\t"<<packpath(p)<<"\n";
        found=true;break;
      }
    }
    if(!found)abort();
  }
}
