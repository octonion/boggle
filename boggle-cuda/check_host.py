#!/usr/bin/env python3
"""Independent board generator + path oracle tests for HOST_ONLY GPU logic.

This tests host compilation of the GPU DFS, NOT execution on a CUDA GPU.
"""
import collections
import pathlib
import subprocess
import tempfile
import unittest
import sys

EXE=pathlib.Path(sys.argv[1]).resolve() if len(sys.argv)>1 else pathlib.Path('./boggle_hostcheck').resolve()
sys.argv=[sys.argv[0]]
U32=(1<<32)-1
U64=(1<<64)-1

def mix(x):
    x=(x+0x9e3779b97f4a7c15)&U64
    x=((x^(x>>30))*0xbf58476d1ce4e5b9)&U64
    x=((x^(x>>27))*0x94d049bb133111eb)&U64
    return x ^ (x>>31)

class Rng:
    def __init__(self,seed):self.state=seed
    def next(self):
        old=self.state
        self.state=(old*6364136223846793005+1442695040888963407)&U64
        x=(((old>>18)^old)>>27)&U32
        rot=old>>59
        return ((x>>rot)|(x<<((-rot)&31)))&U32
    def uniform(self,bound):
        threshold=(1<<32)%bound
        while True:
            x=self.next()
            if x>=threshold:return x%bound

def board(dice,seed,i):
    r=Rng(mix(seed^mix(i)))
    indices=list(range(len(dice)))
    for j in range(len(dice)-1,0,-1):
        k=r.uniform(j+1)
        indices[j],indices[k]=indices[k],indices[j]
    return ''.join(dice[d][r.uniform(6)] for d in indices)

def tiles(w):
    w=w.lower()
    out=[]
    i=0
    while i<len(w):
        c=w[i]
        if not ('a'<=c<='z'):return ''
        if c=='q':
            if i+1>=len(w) or w[i+1]!='u':return ''
            i+=1
        out.append(c)
        i+=1
    return ''.join(out) if len(out)>=3 else ''

def find_on_board(b,w):
    t=tiles(w)
    if not t:return False
    side=int(len(b)**.5)
    assert side*side==len(b)
    def go(i,j,used):
        if i==len(t):return True
        r,c=divmod(j,side)
        for dr in (-1,0,1):
            for dc in (-1,0,1):
                rr,cc=r+dr,c+dc
                if 0<=rr<side and 0<=cc<side and (dr or dc):
                    nxt=rr*side+cc
                    if not (used>>nxt)&1 and b[nxt]==t[i] and go(i+1,nxt,used|(1<<nxt)):
                        return True
        return False
    return any(c==t[0] and go(1,j,1<<j) for j,c in enumerate(b))

class Tests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root=pathlib.Path(self.tmp.name)
    def inputs(self,dice,words):
        a,b=self.root/'dice.cub',self.root/'words.txt'
        a.write_text('\n'.join(dice)+'\n')
        b.write_text('\n'.join(words)+'\n')
        return a,b
    def run_gpu_emulator(self,dice,words,sims,workers,seed=42,min_length=3):
        a,b=self.inputs(dice,words)
        out=self.root/'out.csv'
        p=subprocess.run([str(EXE),str(a),str(b),'--sims',str(sims),'--workers',str(workers),
                          '--seed',str(seed),'--shards','4','--csv',str(out),'--min-length',str(min_length)],
                         capture_output=True,text=True)
        self.assertEqual(p.returncode,0,p.stderr)
        parsed={}
        lines=out.read_text().splitlines()
        self.assertEqual(lines[0],'word,frequency')
        for line in lines[1:]:
            w,c=line.split(',')
            parsed[w]=int(c)
        return parsed
    def test_all_a_once_per_board(self):
        dice=['aaaaaa']*16
        words=['aaa','aaaa','a'*16,'a'*17,'aab']
        for workers in (1,2,8):
            self.assertEqual(self.run_gpu_emulator(dice,words,17,workers),
                             {'aaa':17,'aaaa':17,'a'*16:17})
    def test_qu_and_min_length(self):
        dice=['qqqqqq']*8+['aaaaaa']*8
        words=['qua','quaa','quququ','quququa','aaa','aaaa','bqz','qu']
        a=self.run_gpu_emulator(dice,words,13,3,min_length=3)
        self.assertNotIn('qua',a)
        self.assertNotIn('bqz',a)
        self.assertEqual({k:v for k,v in a.items() if k.startswith('qu')},
                         {'quaa':13,'quququ':13,'quququa':13})
        b=self.run_gpu_emulator(dice,words,13,3,min_length=5)
        self.assertNotIn('aaa',b)
        self.assertNotIn('aaaa',b)
        self.assertNotIn('quaa',b)
    def test_independent_4x4(self):
        dice=[letter*6 for letter in 'aabbccddeeffgghh']
        words=['abc','ace','cab','bad','bed','cafe','face','feed','fade','aged',
               'dead','egg','dad','aabb','abcde','qqq','ab','ab!','the']
        expected=collections.Counter()
        for i in range(65):
            b=board(dice,78,i)
            for w in set(words):
                if find_on_board(b,w):expected[w]+=1
        for workers in (1,2,7):
            with self.subTest(workers=workers):
                self.assertEqual(self.run_gpu_emulator(dice,words,65,workers,78),dict(expected))
    def test_independent_5x5(self):
        dice=[letter*6 for letter in 'aaaaabbbbbcccccdddddeeeee']
        words=['aaa','bbb','ccc','ddd','eee','abc','edc','deed','abed','abcde','a'*25,'a'*26]
        expected=collections.Counter()
        for i in range(31):
            b=board(dice,978,i)
            for w in set(words):
                if find_on_board(b,w):expected[w]+=1
        for workers in (1,3,8):
            self.assertEqual(self.run_gpu_emulator(dice,words,31,workers,978),dict(expected))
    def test_board_stream(self):
        dice=['abcdef','ghijkl','mnopqr','stuvwx']*4
        a,b=self.inputs(dice,['aaa'])
        for idx in (0,1,2,10000):
            p=subprocess.run([str(EXE),str(a),str(b),'--seed','178','--dump-board',str(idx)],
                             capture_output=True,text=True,check=True)
            self.assertEqual(p.stdout.strip().replace(' ',''),board(dice,178,idx))
    def test_stamp_wrap(self):
        # Exactly one worker crosses the 16-bit epoch rollover threshold.
        dice=['aaaaaa']*16
        self.assertEqual(self.run_gpu_emulator(dice,['aaa','aaaa'],65540,1),
                         {'aaa':65540,'aaaa':65540})

if __name__=='__main__':unittest.main(verbosity=2)
