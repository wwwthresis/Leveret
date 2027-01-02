# Sourced by build.sh and test.sh: lets `use buffer;` find src/text/buffer and so on.
stdlib=${HAREPATH:-$(hare version -v | awk '/^HAREPATH:/ { f = 1; next } /^[^ \t]/ { f = 0 } f { print $1 }' | paste -sd:)}
export HAREPATH="src/text:src/code:src/system:src/extras:$stdlib"
