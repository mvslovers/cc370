O2       CSECT
         ENTRY O2LBL
         DC    A(O1)
         DC    A(LBL2+4)
O2LBL    DC    CL8'o2'
         EXTRN LBL2
         EXTRN O1
         END
