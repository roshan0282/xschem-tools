v {xschem version=3.4.8RC file_version=1.2
}
G {}
K {}
V {}
S {}
E {}
C {inv_ihp.sym} 0 0 0 0 {name=x1}
C {lab_pin.sym} -40 0 0 0 {name=l1 sig_type=std_logic lab=in}
C {lab_pin.sym} 40 0 0 1 {name=l2 sig_type=std_logic lab=out}
C {lab_pin.sym} 0 -40 0 0 {name=l3 sig_type=std_logic lab=vdd}
C {lab_pin.sym} 0 40 0 0 {name=l4 sig_type=std_logic lab=0}
C {sg13g2_pr/sg13_lv_nmos.sym} 300 0 0 0 {name=M3
l=0.5u
w=5u
ng=1
m=1
model=sg13_lv_nmos
spiceprefix=X
}
C {lab_pin.sym} 280 0 0 0 {name=l9 sig_type=std_logic lab=in}
C {lab_pin.sym} 320 -30 0 1 {name=l10 sig_type=std_logic lab=d3}
C {lab_pin.sym} 320 30 0 1 {name=l11 sig_type=std_logic lab=0}
C {lab_pin.sym} 320 0 0 1 {name=l12 sig_type=std_logic lab=0}
C {vsource.sym} -300 0 0 0 {name=VDD value=1.2 savecurrent=false lvs_ignore=open}
C {lab_pin.sym} -300 -30 0 0 {name=l5 sig_type=std_logic lab=vdd}
C {lab_pin.sym} -300 30 0 0 {name=l6 sig_type=std_logic lab=0}
C {vsource.sym} -200 0 0 0 {name=VIN value=0.6 savecurrent=false lvs_ignore=open}
C {lab_pin.sym} -200 -30 0 0 {name=l7 sig_type=std_logic lab=in}
C {lab_pin.sym} -200 30 0 0 {name=l8 sig_type=std_logic lab=0}
C {vsource.sym} -100 0 0 0 {name=VD3 value=0.8 savecurrent=false lvs_ignore=open}
C {lab_pin.sym} -100 -30 0 0 {name=l13 sig_type=std_logic lab=d3}
C {lab_pin.sym} -100 30 0 0 {name=l14 sig_type=std_logic lab=0}
