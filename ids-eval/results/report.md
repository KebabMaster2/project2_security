# ISCXIDS2012 results

| File | Category | Flows | Attack flows | Share |
|---|---|---|---|---|
| TestbedMonJun14Flows.xml | http-dos | 171380 | 3776 | 2.20% |
| TestbedSatJun12Flows.xml | labelled-day-category-unverified | 133193 | 2086 | 1.57% |
| TestbedSunJun13Flows.xml | infiltration | 275528 | 20358 | 7.39% |
| TestbedThuJun17-1Flows.xml | ssh-bruteforce | 186138 | 0 | 0.00% |
| TestbedThuJun17-2Flows.xml | ssh-bruteforce | 149625 | 5022 | 3.36% |
| TestbedThuJun17-3Flows.xml | ssh-bruteforce | 61832 | 197 | 0.32% |
| TestbedTueJun15-1Flows.xml | ddos-irc-botnet | 192041 | 1 | 0.00% |
| TestbedTueJun15-2Flows.xml | ddos-irc-botnet | 183623 | 1 | 0.00% |
| TestbedTueJun15-3Flows.xml | ddos-irc-botnet | 196034 | 37458 | 19.11% |
| TestbedWedJun16-1Flows.xml | normal-day | 182968 | 1 | 0.00% |
| TestbedWedJun16-2Flows.xml | normal-day | 142371 | 3 | 0.00% |
| TestbedWedJun16-3Flows.xml | normal-day | 196924 | 7 | 0.00% |

Accuracy of always answering 'normal': 0.9667

| Method | Scope | TP | FP | FN | TN | Precision | Recall | F1 | FPR |
|---|---|---|---|---|---|---|---|---|---|
| rules | all | 45208 | 240832 | 23702 | 1761915 | 0.1580 | 0.6560 | 0.2547 | 0.1203 |
| rules | TestbedMonJun14Flows.xml [http-dos] | 2139 | 15643 | 1637 | 151961 | 0.1203 | 0.5665 | 0.1984 | 0.0933 |
| rules | TestbedSatJun12Flows.xml [labelled-day-category-unverified] | 961 | 5333 | 1125 | 125774 | 0.1527 | 0.4607 | 0.2294 | 0.0407 |
| rules | TestbedSunJun13Flows.xml [infiltration] | 16425 | 47663 | 3933 | 207507 | 0.2563 | 0.8068 | 0.3890 | 0.1868 |
| rules | TestbedThuJun17-1Flows.xml [ssh-bruteforce] | 0 | 17207 | 0 | 168931 | 0.0000 | n/a | 0.0000 | 0.0924 |
| rules | TestbedThuJun17-2Flows.xml [ssh-bruteforce] | 5012 | 14142 | 10 | 130461 | 0.2617 | 0.9980 | 0.4146 | 0.0978 |
| rules | TestbedThuJun17-3Flows.xml [ssh-bruteforce] | 149 | 2061 | 48 | 59574 | 0.0674 | 0.7563 | 0.1238 | 0.0334 |
| rules | TestbedTueJun15-1Flows.xml [ddos-irc-botnet] | 0 | 27583 | 1 | 164457 | 0.0000 | 0.0000 | 0.0000 | 0.1436 |
| rules | TestbedTueJun15-2Flows.xml [ddos-irc-botnet] | 0 | 11254 | 1 | 172368 | 0.0000 | 0.0000 | 0.0000 | 0.0613 |
| rules | TestbedTueJun15-3Flows.xml [ddos-irc-botnet] | 20522 | 12780 | 16936 | 145796 | 0.6162 | 0.5479 | 0.5800 | 0.0806 |
| rules | TestbedWedJun16-1Flows.xml [normal-day] | 0 | 14686 | 1 | 168281 | 0.0000 | 0.0000 | 0.0000 | 0.0803 |
| rules | TestbedWedJun16-2Flows.xml [normal-day] | 0 | 4955 | 3 | 137413 | 0.0000 | 0.0000 | 0.0000 | 0.0348 |
| rules | TestbedWedJun16-3Flows.xml [normal-day] | 0 | 67525 | 7 | 129392 | 0.0000 | 0.0000 | 0.0000 | 0.3429 |
| random_forest_grouped_cv | all | 67009 | 1869 | 1901 | 2000878 | 0.9729 | 0.9724 | 0.9726 | 0.0009 |
| random_forest_grouped_cv | TestbedMonJun14Flows.xml [http-dos] | 3323 | 97 | 453 | 167507 | 0.9716 | 0.8800 | 0.9236 | 0.0006 |
| random_forest_grouped_cv | TestbedSatJun12Flows.xml [labelled-day-category-unverified] | 2086 | 110 | 0 | 130997 | 0.9499 | 1.0000 | 0.9743 | 0.0008 |
| random_forest_grouped_cv | TestbedSunJun13Flows.xml [infiltration] | 19288 | 196 | 1070 | 254974 | 0.9899 | 0.9474 | 0.9682 | 0.0008 |
| random_forest_grouped_cv | TestbedThuJun17-1Flows.xml [ssh-bruteforce] | 0 | 83 | 0 | 186055 | 0.0000 | n/a | 0.0000 | 0.0004 |
| random_forest_grouped_cv | TestbedThuJun17-2Flows.xml [ssh-bruteforce] | 5022 | 40 | 0 | 144563 | 0.9921 | 1.0000 | 0.9960 | 0.0003 |
| random_forest_grouped_cv | TestbedThuJun17-3Flows.xml [ssh-bruteforce] | 193 | 30 | 4 | 61605 | 0.8655 | 0.9797 | 0.9190 | 0.0005 |
| random_forest_grouped_cv | TestbedTueJun15-1Flows.xml [ddos-irc-botnet] | 1 | 62 | 0 | 191978 | 0.0159 | 1.0000 | 0.0312 | 0.0003 |
| random_forest_grouped_cv | TestbedTueJun15-2Flows.xml [ddos-irc-botnet] | 1 | 42 | 0 | 183580 | 0.0233 | 1.0000 | 0.0455 | 0.0002 |
| random_forest_grouped_cv | TestbedTueJun15-3Flows.xml [ddos-irc-botnet] | 37084 | 1112 | 374 | 157464 | 0.9709 | 0.9900 | 0.9804 | 0.0070 |
| random_forest_grouped_cv | TestbedWedJun16-1Flows.xml [normal-day] | 1 | 44 | 0 | 182923 | 0.0222 | 1.0000 | 0.0435 | 0.0002 |
| random_forest_grouped_cv | TestbedWedJun16-2Flows.xml [normal-day] | 3 | 20 | 0 | 142348 | 0.1304 | 1.0000 | 0.2308 | 0.0001 |
| random_forest_grouped_cv | TestbedWedJun16-3Flows.xml [normal-day] | 7 | 33 | 0 | 196884 | 0.1750 | 1.0000 | 0.2979 | 0.0002 |
| random_forest_unseen_day | all | 27803 | 2768 | 41107 | 1999979 | 0.9095 | 0.4035 | 0.5590 | 0.0014 |
| random_forest_unseen_day | TestbedMonJun14Flows.xml [http-dos] | 1638 | 773 | 2138 | 166831 | 0.6794 | 0.4338 | 0.5295 | 0.0046 |
| random_forest_unseen_day | TestbedSatJun12Flows.xml [labelled-day-category-unverified] | 2086 | 122 | 0 | 130985 | 0.9447 | 1.0000 | 0.9716 | 0.0009 |
| random_forest_unseen_day | TestbedSunJun13Flows.xml [infiltration] | 19142 | 384 | 1216 | 254786 | 0.9803 | 0.9403 | 0.9599 | 0.0015 |
| random_forest_unseen_day | TestbedThuJun17-1Flows.xml [ssh-bruteforce] | 0 | 96 | 0 | 186042 | 0.0000 | n/a | 0.0000 | 0.0005 |
| random_forest_unseen_day | TestbedThuJun17-2Flows.xml [ssh-bruteforce] | 4600 | 45 | 422 | 144558 | 0.9903 | 0.9160 | 0.9517 | 0.0003 |
| random_forest_unseen_day | TestbedThuJun17-3Flows.xml [ssh-bruteforce] | 177 | 23 | 20 | 61612 | 0.8850 | 0.8985 | 0.8917 | 0.0004 |
| random_forest_unseen_day | TestbedTueJun15-1Flows.xml [ddos-irc-botnet] | 1 | 1092 | 0 | 190948 | 0.0009 | 1.0000 | 0.0018 | 0.0057 |
| random_forest_unseen_day | TestbedTueJun15-2Flows.xml [ddos-irc-botnet] | 1 | 46 | 0 | 183576 | 0.0213 | 1.0000 | 0.0417 | 0.0003 |
| random_forest_unseen_day | TestbedTueJun15-3Flows.xml [ddos-irc-botnet] | 147 | 61 | 37311 | 158515 | 0.7067 | 0.0039 | 0.0078 | 0.0004 |
| random_forest_unseen_day | TestbedWedJun16-1Flows.xml [normal-day] | 1 | 54 | 0 | 182913 | 0.0182 | 1.0000 | 0.0357 | 0.0003 |
| random_forest_unseen_day | TestbedWedJun16-2Flows.xml [normal-day] | 3 | 26 | 0 | 142342 | 0.1034 | 1.0000 | 0.1875 | 0.0002 |
| random_forest_unseen_day | TestbedWedJun16-3Flows.xml [normal-day] | 7 | 46 | 0 | 196871 | 0.1321 | 1.0000 | 0.2333 | 0.0002 |
