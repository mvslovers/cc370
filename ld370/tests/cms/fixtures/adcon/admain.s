ADMAIN   CSECT
         STM   14,12,12(13)
         LR    12,15
         USING ADMAIN,12
         L     1,ACON
         L     15,VCON
         BALR  14,15
         L     14,12(,13)
         LM    0,12,20(13)
         BR    14
         EXTRN ADDAT
ACON     DC    A(ADDAT)
VCON     DC    V(ADSUB)
         END
