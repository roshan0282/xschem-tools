v {xschem version=3.4.8RC file_version=1.2
}
G {}
K {}
V {}
S {}
E {}
C {sky130_fd_pr/nfet_01v8.sym} 0 0 0 0 {name=M1 L=0.15 W=1 nf=1 mult=1 model=nfet_01v8 spiceprefix=X}
C {sky130_fd_pr/nfet_01v8.sym} 200 0 0 0 {name=M5[1:0] L=0.15 W=1 nf=1 mult=1 model=nfet_01v8 spiceprefix=X}
C {inv.sym} 0 300 0 0 {name=x2[1:0]}
C {inv.sym} 300 300 0 0 {name=x3}
C {lab_pin.sym} -100 0 0 0 {name=l1 lab=g}
C {ipin.sym} -100 100 0 0 {name=p1 lab=a}
