from typing import TYPE_CHECKING

from .a import first as public, plain
from .b import *

if TYPE_CHECKING:
    from .a import swapped
else:
    from .b import swapped

try:
    from .c import tried
except ImportError:
    from .b import tried
