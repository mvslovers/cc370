O1       START 4096
         DC    A(LBL1)
         DC    A(O2LBL)
         DC    V(O2)
LBL1     DC    CL8'o1'
         ENTRY LBL2
LBL2     DC    CL8'lbl2'
         DC    A(O1B+4)
         DC    A(LBL3)
O1B      CSECT
         DC    A(O1)
         DC    A(LBL1)
         DC    CL8'o1b'
         ENTRY LBL3
LBL3     DC    CL8'lbl3'
         EXTRN O2LBL
         END
