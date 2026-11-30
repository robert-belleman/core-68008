\ demo.fs - pasted into eForth by test/forth/f1.txt (LF line ends)
: FIB ( n -- fib ) DUP 2 < IF EXIT THEN DUP 1- RECURSE SWAP 2 - RECURSE + ;
: PRIME? ( n -- f )
  DUP 2 < IF DROP 0 EXIT THEN
  DUP 2 ?DO DUP I MOD 0= IF DROP 0 UNLOOP EXIT THEN LOOP DROP -1 ;
: PRIMES ( n -- ) CR 0 ?DO I PRIME? IF I . THEN LOOP ;
( a comment ) \ another comment
.( demo done)
