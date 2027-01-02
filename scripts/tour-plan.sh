prepare "$phone"
look "$phone" light large
for v in A B D E; do shot "$phone" "search-$v-light" transfers "--search-variant=$v"; done
shot "$phone" log-light log
shot "$phone" steppers-light tour-page-steppers
shot "$phone" peers-light settings-peers
xcrun simctl spawn "$phone" log show --last 5m --predicate 'eventMessage CONTAINS "TOUR"' > "$OUT/tour.log" 2>&1
all "$phone" phone-light
look "$phone" dark large
for v in A B D E; do shot "$phone" "search-$v-dark" transfers "--search-variant=$v"; done
shot "$phone" steppers-dark tour-page-steppers
all "$phone" phone-dark
look "$phone" light $BIG; all "$phone" phone-big
xcrun simctl shutdown "$phone"
for x in "$pad pad" "$duo duo"; do set -- $x; [ $# = 2 ] || continue
  prepare "$1"; look "$1" light large; all "$1" "$2"; xcrun simctl shutdown "$1"; done
