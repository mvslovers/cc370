* cc370#959: an absolute displacement outside 0..4095 (IFO208)
* Valid controls (4095) sit between the cases; nothing stores.
T        CSECT
         USING *,15
         LA    2,4095
         LA    2,4096
         LA    2,-1
         LA    2,4095(3)
         LA    2,-1(3)
         LA    2,4096(0,3)
         L     2,4096(3)
         LM    2,3,4096(5)
         LM    2,3,-1(5)
         SLL   2,4095
         SLL   2,4096
         SLL   2,-1
         CLI   4095(5),0
         CLI   4096(5),0
         CLI   -1,0
         TS    4096(5)
         CLC   4095(2,5),0(5)
         CLC   4096(2,5),0(5)
         CLC   0(2,5),-1(5)
         LA    2,W
         USING 4096,9
         LA    2,5000
         LA    2,-1
W        DS    F
         END
