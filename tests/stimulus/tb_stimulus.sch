v {xschem version=3.4.8RC file_version=1.2}
G {}
K {}
V {}
S {}
E {}
C {xschem_tools/vpulse.sym} 0 0 0 0 {name=V0}
C {lab_pin.sym} 0 -30 0 0 {name=l0a lab=n0}
C {lab_pin.sym} 0 30 0 0 {name=l0b lab=0}
C {res.sym} 150 0 0 0 {name=R0 value=1k}
C {lab_pin.sym} 150 -30 0 0 {name=l0c lab=n0}
C {lab_pin.sym} 150 30 0 0 {name=l0d lab=0}
C {xschem_tools/vsin.sym} 450 0 0 0 {name=V1}
C {lab_pin.sym} 450 -30 0 0 {name=l1a lab=n1}
C {lab_pin.sym} 450 30 0 0 {name=l1b lab=0}
C {res.sym} 600 0 0 0 {name=R1 value=1k}
C {lab_pin.sym} 600 -30 0 0 {name=l1c lab=n1}
C {lab_pin.sym} 600 30 0 0 {name=l1d lab=0}
C {xschem_tools/vpwl.sym} 900 0 0 0 {name=V2}
C {lab_pin.sym} 900 -30 0 0 {name=l2a lab=n2}
C {lab_pin.sym} 900 30 0 0 {name=l2b lab=0}
C {res.sym} 1050 0 0 0 {name=R2 value=1k}
C {lab_pin.sym} 1050 -30 0 0 {name=l2c lab=n2}
C {lab_pin.sym} 1050 30 0 0 {name=l2d lab=0}
C {xschem_tools/vexp.sym} 1350 0 0 0 {name=V3}
C {lab_pin.sym} 1350 -30 0 0 {name=l3a lab=n3}
C {lab_pin.sym} 1350 30 0 0 {name=l3b lab=0}
C {res.sym} 1500 0 0 0 {name=R3 value=1k}
C {lab_pin.sym} 1500 -30 0 0 {name=l3c lab=n3}
C {lab_pin.sym} 1500 30 0 0 {name=l3d lab=0}
C {xschem_tools/vpulse.sym} 1800 0 0 0 {name=V4 dc=0.9}
C {lab_pin.sym} 1800 -30 0 0 {name=l4a lab=n4}
C {lab_pin.sym} 1800 30 0 0 {name=l4b lab=0}
C {res.sym} 1950 0 0 0 {name=R4 value=1k}
C {lab_pin.sym} 1950 -30 0 0 {name=l4c lab=n4}
C {lab_pin.sym} 1950 30 0 0 {name=l4d lab=0}
C {xschem_tools/ipulse.sym} 0 300 0 0 {name=I5}
C {lab_pin.sym} 0 270 0 0 {name=l5a lab=0}
C {lab_pin.sym} 0 330 0 0 {name=l5b lab=n5}
C {res.sym} 150 300 0 0 {name=R5 value=1k}
C {lab_pin.sym} 150 270 0 0 {name=l5c lab=n5}
C {lab_pin.sym} 150 330 0 0 {name=l5d lab=0}
C {xschem_tools/isin.sym} 450 300 0 0 {name=I6}
C {lab_pin.sym} 450 270 0 0 {name=l6a lab=0}
C {lab_pin.sym} 450 330 0 0 {name=l6b lab=n6}
C {res.sym} 600 300 0 0 {name=R6 value=1k}
C {lab_pin.sym} 600 270 0 0 {name=l6c lab=n6}
C {lab_pin.sym} 600 330 0 0 {name=l6d lab=0}
C {xschem_tools/ipwl.sym} 900 300 0 0 {name=I7}
C {lab_pin.sym} 900 270 0 0 {name=l7a lab=0}
C {lab_pin.sym} 900 330 0 0 {name=l7b lab=n7}
C {res.sym} 1050 300 0 0 {name=R7 value=1k}
C {lab_pin.sym} 1050 270 0 0 {name=l7c lab=n7}
C {lab_pin.sym} 1050 330 0 0 {name=l7d lab=0}
C {xschem_tools/iexp.sym} 1350 300 0 0 {name=I8}
C {lab_pin.sym} 1350 270 0 0 {name=l8a lab=0}
C {lab_pin.sym} 1350 330 0 0 {name=l8b lab=n8}
C {res.sym} 1500 300 0 0 {name=R8 value=1k}
C {lab_pin.sym} 1500 270 0 0 {name=l8c lab=n8}
C {lab_pin.sym} 1500 330 0 0 {name=l8d lab=0}
C {xschem_tools/vpulse.sym} 2250 0 0 0 {name=V9 ac=1}
C {lab_pin.sym} 2250 -30 0 0 {name=l9a lab=n9}
C {lab_pin.sym} 2250 30 0 0 {name=l9b lab=0}
C {res.sym} 2400 0 0 0 {name=R9 value=1k}
C {lab_pin.sym} 2400 -30 0 0 {name=l9c lab=n9}
C {lab_pin.sym} 2400 30 0 0 {name=l9d lab=0}
C {code_shown.sym} -900 -330 0 0 {name=SIMCMD only_toplevel=true
value="* xschem-tools stimulus check
.control
op
print v(n0) v(n4)
let op_pulse = v(n0)
let op_dc = v(n4)
print op_pulse op_dc
tran 1n 2u
meas tran pulse_max max v(n0)
meas tran sin_max max v(n1)
meas tran sin_min min v(n1)
meas tran pwl_end find v(n2) at=2u
meas tran exp_max max v(n3)
meas tran ipulse_max max v(n5)
meas tran isin_max max v(n6)
meas tran ipwl_end find v(n7) at=2u
meas tran iexp_max max v(n8)
ac lin 3 1k 2k
meas ac ac_mag find vm(n9) at=1.5k
.endc
"}
