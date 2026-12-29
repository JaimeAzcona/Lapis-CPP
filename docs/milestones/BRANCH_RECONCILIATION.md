# Branch reconciliation plan

**A plan only. No branch was merged and the release branch was not changed.** Every step below needs the operator's approval. Compared on 2026-12-28: `m8-wip` at `b2829c2` and `lapis-release-engineering` at `78ca264`. They parted at `ac1027b`.

## Result

- **The release branch lacks no editor or transport fix.** It already contains the transport work of M8.3a phase 1. Eight commits on `m8-wip` touch `Source` and are missing there. All of them serve only the graph.
- **`m8-wip` lacks real editor fixes that the release branch has.** Some of them prevent loss of the user's files.
- A trial merge of the two commits, done without touching a branch, gives no text conflict. That says nothing about behaviour. It will change once M8.3b edits `LclMain.pas`.

## On `m8-wip` only

| Commit | Content | For the release branch |
| --- | --- | --- |
| `7f35317` `e63a0d7` `774cae6` `ebc9cb2` `486b650` | Rules inside `SpiderBroker.pas` | No. No product code creates a broker there, and M8.3b replaces these rules. |
| `d59dd27` | Passive policy, `SpiderAnalysisPolicy.pas`, an activity counter in `LspClient.pas` | No. M8.3b removes the policy unit. |
| `17171a1` `4481901` | Size of the text sent to a server, in `LspDocuments.pas` and `LspSession.pas` | No. Only the broker reads it. |

The release branch still carries the broker of phase 1. It is not used, so it does no harm.

## On the release branch only

| Commit | What it fixes or adds | For `m8-wip` | Needs | Risk |
| --- | --- | --- | --- | --- |
| `829dcb2` | **Loss of files.** `m8-wip` deletes a hand-written manifest when XP themes are off, overwrites a hand-written resource script, header or `Makefile.win`, and deletes a static library before its replacement exists. Also custom make goals and non-ASCII toolchain paths. | **First** | `dc21478` | Medium: it changes how every project is built |
| `dc21478` | GCC writes a wrongly named program when its path has non-ASCII characters. Also the new project starters. | With `829dcb2` | – | Medium |
| `6e8455e` | A new Python project does not overwrite existing files. `.pyi` and `.pyw` are treated alike everywhere. | Second | `dc21478`, `ceeb188` | Low |
| `6f69503` | The debugger finds its data folder after WinLibs was moved, and compiler paths are checked. Also the toolchain setup. | Second, only the part in `LclDebug.pas` | The whole commit needs `22e3f73`, `88c51c2`, `a109514` | High as a whole |
| `4293348` | Theme test accepts the first-launch status | With `88c51c2` only | – | Low |
| `a109514` `6ca84c9` `22e3f73` `88c51c2` `ceeb188` `55105ed` | Settings folders, settings pages, toolchain setup, first launch, icons | Not needed for M8 | each other | They edit `LclMain.pas`, as M8.3b does |
| `57e42df` `8157f20` `243e6f4` `2754715` `78ca264` | Packaging and its records | No | – | – |

The defects were read from the source of both branches. They were not reproduced on `m8-wip`.

## Proposed order

1. **Move the build fixes to `m8-wip`:** `dc21478`, then `829dcb2`, as cherry-picks with `-x`. Leave out changes of the starters if they need later commits. Check with `ReleaseProjectTests`, the project part of the IDE tests and one build with each toolchain.
2. **Then `6e8455e`**, with the Python project tests.
3. **Then the debugger's data folder** from `6f69503`, as a small change of its own, with the debugger tests.
4. **Leave settings, icons and packaging where they are.** They meet M8 when the milestone is integrated.
5. **Bring M8 to the release branch only after M8.3b is accepted**, as one reviewed integration with the production gate closed. Run both regression matrices on the result.

Steps 1–3 come before wider use of builds from `m8-wip`, because step 1 concerns the user's files. They do not block M8.3b.

## What can go wrong

- **`LclMain.pas`** is edited on both sides. Each month apart makes step 5 harder. M8.3b keeps its own changes there small.
- **Same behaviour, two histories.** A cherry-pick gives a second commit with the same change. Git usually merges it without a conflict, but a later correction on one side only does not carry over. The `-x` line shows where it came from.
- **Old tests on new behaviour.** Some M8 tests start the IDE with a settings file beside it. `a109514` moves that file. Nothing in steps 1–3 depends on it.
