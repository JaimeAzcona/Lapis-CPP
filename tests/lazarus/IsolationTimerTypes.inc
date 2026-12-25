  // Only the UI thread updates the measurements. The sender shares just
  // the start time and CPU counter of the outstanding WM_NULL.
  TStall = class(TThread)
  private
    Lock: TRTLCriticalSection;
    Timer, Wake: THandle;
    Sent, Boundary: Int64;
    SentCycles, BoundaryCycles: QWord;
    Active: Boolean;
    procedure Observe(Stop: Int64; Cycles: QWord; Delivered: Boolean);
  public
    Window: HWND;
    Samples: Integer;
    DialogMs: Double;
    Worst, Since: Int64; // Since: when the longest wait began
    // When the graph began to work for this attempt, 0: not yet. The caller sets both.
    // Late is the longest wait that ended after that. Graph work caused none of the others.
    Work, Late: Int64;
    Busy: QWord; // processor cycles the UI thread used during it
    UI: THandle;
    constructor Create(Suspended: Boolean);
    destructor Destroy; override;
    procedure Arm;
    procedure Finish;
    procedure Execute; override;
  end;

  // How long pieces of work on the UI thread took by the clock.
  TSlices = record
    Count, Over2, Over8: Integer;
    Longest: Double;
    procedure Add(Took: Double);
    function Text: String;
  end;

