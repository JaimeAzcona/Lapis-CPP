// Another program. Its Plain and its One have nothing to do with those of main.cpp.


struct Plain { int another; };
struct One : Plain {}; //~ One>Plain@4
struct Alone {};
struct Single : Alone {}; //= Single>Alone V
int other() { return 0; }
