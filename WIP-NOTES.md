# Result lists (branch m83a-lists)

State: `Source/Lazarus/LclResultList.pas` holds the new list. The native box gets empty strings, texts are made when shown.
Cause, measured with 61,847 rows of 424 characters: native LB_INSERTSTRING 99 s (it copies all strings while it grows; 1.8 s with
storage reserved), linear file cache lookup (slow text comparison) 13.5 s, FindEditor 0.4 s per open editor, naming 0.06 s.
Pixels, typing, keys, LB_GETTEXT from other processes and MSAA names are the same as those of the native list (compared by a probe).
Next: tests/lazarus/ResultListTests.pas, EditorTests in full, IDE view tests.
