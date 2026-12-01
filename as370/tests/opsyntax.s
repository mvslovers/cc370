* cc370#946: malformed machine operands -- IFO170, IFO234, IFO178
* Valid controls sit between them; CLC keeps RENT quiet (no IFO229).
T        CSECT
         USING *,15
         LR    2,3
         LR    2,/
         LR    2,3+
         LR    2,)
         LR    2,3+-1
         LR    2,3*/1
         LR    2,3//1
         LR    2,3)
         LA    2,+1
         LR    2,3
         CLC   0(2,5)(4),W
         CLC   W(4)X,W
         CLC   W(2),/
         CLC   W(2),W+
         L     2,W(3)(4)
         L     2,W(3)X
         LA    2,4((3),5)
         L     2,(W-T)(9)
         CLC   W(2),W
W        DS    F
         END
