#include "far.h"
struct Third {};
struct Thin {};
struct FromFar : Far {}; //= FromFar>Far
#define BASE Third
struct ViaMacro : BASE {}; //= ViaMacro>Third
struct Missing : Nowhere {}; //=
struct Outer { struct Inner {}; struct InnerKid : Inner {}; }; //= InnerKid>Inner V
struct FromInner final : Outer::Inner {}; //= FromInner>Inner V
struct UseDecl { using Thin = ::Third; struct K : Thin {}; }; //= K>Third V
#if 1
struct Sometimes : Third {}; //= Sometimes>Third
#endif
int more() { return 0; }
