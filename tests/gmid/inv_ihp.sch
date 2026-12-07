v {xschem version=3.4.8RC file_version=1.2
}
G {}
K {}
V {}
S {}
E {}
C {sg13g2_pr/sg13_lv_nmos.sym} 0 0 0 0 {name=M1
l=0.5u
w=10u
ng=2
m=1
model=sg13_lv_nmos
spiceprefix=X
}
C {lab_pin.sym} 20 -30 0 1 {name=l00 sig_type=std_logic lab=out}
C {lab_pin.sym} -20 0 0 0 {name=l01 sig_type=std_logic lab=in}
C {lab_pin.sym} 20 30 0 1 {name=l02 sig_type=std_logic lab=vss}
C {lab_pin.sym} 20 0 0 1 {name=l03 sig_type=std_logic lab=vss}
C {sg13g2_pr/sg13_lv_pmos.sym} 200 0 0 0 {name=M2
l=0.5u
w=20u
ng=4
m=1
model=sg13_lv_pmos
spiceprefix=X
}
C {lab_pin.sym} 220 30 0 1 {name=l2000 sig_type=std_logic lab=out}
C {lab_pin.sym} 180 0 0 0 {name=l2001 sig_type=std_logic lab=in}
C {lab_pin.sym} 220 -30 0 1 {name=l2002 sig_type=std_logic lab=vdd}
C {lab_pin.sym} 220 0 0 1 {name=l2003 sig_type=std_logic lab=vdd}
C {ipin.sym} -200 -100 0 0 {name=p1 lab=in}
C {opin.sym} -200 -60 0 0 {name=p2 lab=out}
C {iopin.sym} -200 -20 0 0 {name=p3 lab=vdd}
C {iopin.sym} -200 20 0 0 {name=p4 lab=vss}
