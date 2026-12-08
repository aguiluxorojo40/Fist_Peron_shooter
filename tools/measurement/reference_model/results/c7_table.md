| # | case | previous state | action | late (now-next) | decision | new state | next shot slot |
|---|---|---|---|---|---|---|---|
| 1 | first shot, immediate | anchor=None,k=0,next=None | update 0 |  | FIRE_FIRST | anchor=0,k=1,next=100000 | 100000 |
| 2 | 1 us early | anchor=0,k=1,next=100000 | update 99999 | -1 | WAIT | anchor=0,k=1,next=100000 | 100000 |
| 3 | exactly on slot | anchor=0,k=1,next=100000 | update 100000 | 0 | FIRE_KEEP(late=0) | anchor=0,k=2,next=200000 | 200000 |
| 4 | late = I-1 | anchor=0,k=1,next=100000 | update 199999 | 99999 | FIRE_KEEP(late=99999) | anchor=0,k=2,next=200000 | 200000 |
| 5 | late = I | anchor=0,k=1,next=100000 | update 200000 | 100000 | FIRE_REANCHOR(late=100000) | anchor=200000,k=1,next=300000 | 300000 |
| 6 | late = I+1 | anchor=0,k=1,next=100000 | update 200001 | 100001 | FIRE_REANCHOR(late=100001) | anchor=200001,k=1,next=300001 | 300001 |
| 7 | late = 3I | anchor=0,k=1,next=100000 | update 400000 | 300000 | FIRE_REANCHOR(late=300000) | anchor=400000,k=1,next=500000 | 500000 |
| 8.1 | consecutive late #1 | anchor=0,k=1,next=100000 | update 150000 | 50000 | FIRE_KEEP(late=50000) | anchor=0,k=2,next=200000 | 200000 |
| 8.2 | consecutive late #2 | anchor=0,k=2,next=200000 | update 280000 | 80000 | FIRE_KEEP(late=80000) | anchor=0,k=3,next=300000 | 300000 |
| 8.3 | consecutive late #3 | anchor=0,k=3,next=300000 | update 390000 | 90000 | FIRE_KEEP(late=90000) | anchor=0,k=4,next=400000 | 400000 |
| 8.4 | consecutive late #4 (>=I) | anchor=0,k=4,next=400000 | update 510000 | 110000 | FIRE_REANCHOR(late=110000) | anchor=510000,k=1,next=610000 | 610000 |
| 9.1 | pause before cooldown ends | anchor=0,k=1,next=100000 | pause 40000 |  | PAUSE(remaining=60000) | anchor=0,k=1,next=100000 | 100000 |
| 9.2 | update while paused | anchor=0,k=1,next=100000 | update 3000000 |  | PAUSED | anchor=0,k=1,next=100000 | 100000 |
| 9.3 | resume 5 s later | anchor=0,k=1,next=100000 | resume 5040000 |  | RESUME | anchor=5000000,k=1,next=5100000 | 5100000 |
| 9.4 | update at resume | anchor=5000000,k=1,next=5100000 | update 5040000 | -60000 | WAIT | anchor=5000000,k=1,next=5100000 | 5100000 |
| 9.5 | 1 us before cooldown ends | anchor=5000000,k=1,next=5100000 | update 5099999 | -1 | WAIT | anchor=5000000,k=1,next=5100000 | 5100000 |
| 9.6 | cooldown ends | anchor=5000000,k=1,next=5100000 | update 5100000 | 0 | FIRE_KEEP(late=0) | anchor=5000000,k=2,next=5200000 | 5200000 |
| 10.1 | pause with cooldown already over | anchor=0,k=1,next=100000 | pause 130000 |  | PAUSE(remaining=0) | anchor=0,k=1,next=100000 | 100000 |
| 10.2 | resume | anchor=0,k=1,next=100000 | resume 500000 |  | RESUME | anchor=400000,k=1,next=500000 | 500000 |
| 10.3 | first update after resume | anchor=400000,k=1,next=500000 | update 500000 | 0 | FIRE_KEEP(late=0) | anchor=400000,k=2,next=600000 | 600000 |
| 11.1 | rpm 600->1200 (remaining 30000, new I=50000) | anchor=0,k=1,next=100000 | rpm (70000, 1200) |  | SET_RPM(1200) | anchor=50000,k=1,next=100000 | 100000 |
| 11.2 | slot reached | anchor=50000,k=1,next=100000 | update 100000 | 0 | FIRE_KEEP(late=0) | anchor=50000,k=2,next=150000 | 150000 |
| 11.3 | next shot one new-I later | anchor=50000,k=2,next=150000 | update 150000 | 0 | FIRE_KEEP(late=0) | anchor=50000,k=3,next=200000 | 200000 |
| 12.1 | rpm 600->300 (remaining 30000 kept, new I=200000) | anchor=0,k=1,next=100000 | rpm (70000, 300) |  | SET_RPM(300) | anchor=-100000,k=1,next=100000 | 100000 |
| 12.2 | slot reached | anchor=-100000,k=1,next=100000 | update 100000 | 0 | FIRE_KEEP(late=0) | anchor=-100000,k=2,next=300000 | 300000 |
| 12.3 | next slot is 200000 later | anchor=-100000,k=2,next=300000 | update 299999 | -1 | WAIT | anchor=-100000,k=2,next=300000 | 300000 |
| 12.4 |  | anchor=-100000,k=2,next=300000 | update 300000 | 0 | FIRE_KEEP(late=0) | anchor=-100000,k=3,next=500000 | 500000 |
| 13.1 | rpm 300->1200 with 190000 remaining (capped to new I=50000) | anchor=0,k=1,next=200000 | rpm (10000, 1200) |  | SET_RPM(1200) | anchor=10000,k=1,next=60000 | 60000 |
| 13.2 | slot reached | anchor=10000,k=1,next=60000 | update 60000 | 0 | FIRE_KEEP(late=0) | anchor=10000,k=2,next=110000 | 110000 |
| 14.1 | first shot at a non-zero instant | anchor=None,k=0,next=None | update 12345 |  | FIRE_FIRST | anchor=12345,k=1,next=112345 | 112345 |
| 14.2 |  | anchor=12345,k=1,next=112345 | update 50000 | -62345 | WAIT | anchor=12345,k=1,next=112345 | 112345 |
| 14.3 |  | anchor=12345,k=1,next=112345 | update 112345 | 0 | FIRE_KEEP(late=0) | anchor=12345,k=2,next=212345 | 212345 |
