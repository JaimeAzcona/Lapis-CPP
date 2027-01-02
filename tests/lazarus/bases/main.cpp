// What DiscoveryLive expects of the real clangd. "//=" and then each base that is shown
// for the classes of the line, with V if it is validated. "//~": validated, or a gap.
#include "far.h"
struct Plain {};
struct Second {};
struct One : Plain {}; //~ One>Plain@4
struct Two : public Plain, private Second {}; //~ Two>Plain@4 Two>Second
struct Deep : One {}; //~ Deep>One@6
using Alias = Second;
typedef Second OldAlias;
struct ViaAlias : Alias {}; //= ViaAlias>Second V
struct ViaTypedef : virtual OldAlias {}; //= ViaTypedef>Second V
namespace a { struct Same {}; }
namespace b { struct Same {}; }
namespace a { struct InA : Same {}; } //= InA>Same@13 V
namespace b { struct InB : Same {}; } //= InB>Same@14 V
namespace b { struct Cross : a::Same {}; } //= Cross>Same@13 V
namespace b { struct Root : ::Second {}; } //= Root>Second V
struct Fwd;
struct FwdUser { Fwd *later; };
struct Fwd {};
struct FromFwd : Fwd {}; //= FromFwd>Fwd@21 V
struct Later;
struct TooEarly : Later {}; //=
template <class T> struct Box {};
struct OfBox : Box<int> {}; //=
template <class T> struct Dep : T {}; //=
template <class T> struct DepBox : Box<T> {}; //= DepBox>Box
template <> struct Box<char> : Second {}; //= Box>Second
int main() { return 0; }
