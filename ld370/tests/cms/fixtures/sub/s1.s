S1       CSECT
         EXTRN EXT1
L1       DC    A(L1-EXT1)
         DC    A(EXT1-L1)
         DC    A(L2-EXT1+4)
L2       DC    F'0'
         DC    A(EXT1)
         DC    CL8's1'
         END
