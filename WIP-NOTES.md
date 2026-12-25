# Result lists (branch m83a-lists)

Done: `Source/Lazarus/LclResultList.pas` holds the new list. The native box gets empty strings, texts are made when shown.
Cause, measured with 61,847 rows of 424 characters: native LB_INSERTSTRING 99 s (it copies all strings while it grows; 1.8 s with
storage reserved), linear file cache lookup (slow text comparison) 13.5 s, FindEditor 0.4 s per open editor, naming 0.06 s.
After: 0.2 s; 121,642 rows 0.4 s (thread time, also with paths of 13 characters).
Pixels, typing, keys, LB_GETTEXT from other processes and MSAA names are the same as those of the native list (compared by a probe).
Texts: a file open when the answer comes shows what its editor had then; any other file is read when its first row is shown and
kept for the list (16 MB, 512 files; read again after that). Reading stops after 30 ms, the other rows follow.
Results: EditorTests 620 passed (with `--toolchains`), `--language-guards` 35, IDE builds, IDE view tests 39. `--result-lists` runs the new part.
Not run: test-lcl.ps1, measure-isolation.ps1 -Trace, a real screen reader, a slow network drive.
