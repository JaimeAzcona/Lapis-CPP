#include <iostream>
#include <string>
#include <vector>
#include <numeric>
#include <map>
#include <memory>

int main() {
    std::vector<int> v{3, 1, 2};
    std::map<std::string, int> m{{"sum", std::accumulate(v.begin(), v.end(), 0)}};
    auto p = std::make_unique<std::string>("cpp-hello");
    std::cout << *p << " sum=" << m["sum"] << '\n';
    return 0;
}
