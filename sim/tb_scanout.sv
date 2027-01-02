// +mode=N +depth2=N : one configuration per run.
module tb_scanout;
  logic pix_clk=0, mem_clk=0;
  always #6.734 pix_clk=~pix_clk;
  always #18.518 mem_clk=~mem_clk;
  logic pix_reset=1, mem_reset=1, enable=0;
  logic mode, depth2; logic [20:0] base=21'h12345; logic [31:0] palette=32'hf0a05010;
  wire req, underrun, base_taken; logic gnt=0, rvalid=0; wire [20:0] addr; wire [3:0] len; logic [31:0] rdata=0;
  logic [1:0] turn=0; wire [5:0] step;          // +turn=N: only 1 and 2 in mode 0 turn the picture
  wire de, hsync, vsync; wire [7:0] gray;
  scanout dut(.*);

  function automatic logic [31:0] word_at(input logic [20:0] a);
    word_at = {a[10:0],a}*32'h9e3779b1 ^ {11'h2a5,a};
  endfunction
  int ht,vt,ha,va,hs0,hs1,vs0,vs1,px,py,pw,ph,wpl;
  bit stall=0, hold_last=0; int served=0, seed=7;
  // Memory: random grant delay, then random gaps between data beats.
  initial forever begin
    @(negedge mem_clk);
    if (req) begin
      logic [20:0] a; int n;
      a=addr; n=len;
      if (n<1 || n>8) $fatal(1,"length %0d",n);
      if (step!==6'd1) $fatal(1,"step %0d",step);
      repeat($urandom(seed)%6) begin
        @(negedge mem_clk);
        if (!req || addr!==a || len!==n) $fatal(1,"request not held");
      end
      while (stall || (hold_last && (a-base)%wpl+n==wpl)) @(negedge mem_clk);
      gnt=1; @(negedge mem_clk); gnt=0;
      for (int i=0;i<n;i++) begin
        repeat($urandom(seed)%3) @(negedge mem_clk);
        if (req) $fatal(1,"overlapping request");
        rvalid=1; rdata=word_at(a+i); @(negedge mem_clk); rvalid=0;
      end
      served+=n;
    end
  end

  int x=-1,y=-1; bit locked=0, was_vs=0, was_hs=0; int black_from=-1, black_lines=0;
  // The start address counts from the scanline before the picture.
  logic [20:0] shown=base; always @(posedge pix_clk) if (y==(py+vt-1)%vt && x==0) shown=base;
  int off=0; always @(posedge pix_clk) off = enable ? 0 : off+1;
  bit compare=0, tolerate=0, is_black=0; int checked=0, late_black=0;
  // Lock to vsync's leading edge, then predict every output.
  always @(negedge pix_clk) if (!pix_reset) begin
    if (locked) begin
      if (x==ht-1) begin x=0; y=(y==vt-1)?0:y+1; end else x++;
      if (de!==(x<ha && y<va)) $fatal(1,"de at %0d,%0d",x,y);
      if (hsync!==(x>=hs0 && x<hs1)) $fatal(1,"hsync at %0d,%0d",x,y);
      if (vsync!==((y>vs0 || (y==vs0 && x>=hs0)) && (y<vs1 || (y==vs1 && x<hs0)))) $fatal(1,"vsync at %0d,%0d",x,y);
      if (de) begin
        if (!(x>=px && x<px+pw && y>=py && y<py+ph)) begin
          if (gray!==0) $fatal(1,"border at %0d,%0d",x,y);
        end else if (compare || tolerate) begin
          int n; logic [31:0] w; logic [1:0] v;
          n=x-px; w=word_at(shown+(y-py)*wpl+(depth2?n/16:n/32));
          v=depth2 ? w[31-2*(n%16) -: 2] : {2{w[31-n%32]}};
          // tolerate: a late line may be black, but then entirely.
          if (x==px) is_black = tolerate && gray===0;
          if (gray!==(is_black ? 8'h00 : palette[8*v +: 8])) $fatal(1,"pixel %0d,%0d is %h, want entry %0d",x,y,gray,v);
          if (x==px+pw-1) late_black += is_black;
          checked++;
        end else if (!enable) begin if (off>16 && gray!==0) $fatal(1,"disabled output"); end
        else if (x==px) begin black_from=(gray===0)?1:0; end
        else if (black_from==1) begin
          if (gray!==0) $fatal(1,"partial line %0d",y);
          if (x==px+pw-1) black_lines++;
        end
      end
    end else if (vsync && !was_vs) begin locked=1; x=hs0; y=vs0; end
    was_vs=vsync;
  end
  // Waits sample on the rising edge: x and y change on the falling edge.
  task late;
    // Finish one line on either side of its deadline, then starve the next.
    compare=0; while (x!=ht-1) @(posedge pix_clk); tolerate=1;
    for (int k=0;k<100;k++) begin
      hold_last=1; while (x!=ht-90+k%90) @(posedge pix_clk);
      hold_last=0; while (x!=40) @(posedge pix_clk);
      stall=1; while (x!=ht-1) @(posedge pix_clk);
      while (x!=40) @(posedge pix_clk);
      stall=0; while (x!=ht-1) @(posedge pix_clk);
    end
    if (late_black<100) $fatal(1,"%0d late lines blanked",late_black);
    tolerate=0; while (x!=ht-1) @(posedge pix_clk);
  endtask
  // Frames are counted from one vertical blank to the next.
  task frame_end; while (y==va+1) @(posedge pix_clk); while (y!=va+1) @(posedge pix_clk); endtask
  initial begin
    if (!$value$plusargs("mode=%b",mode)) mode=0;
    if (!$value$plusargs("depth2=%b",depth2)) depth2=1;
    void'($value$plusargs("turn=%d",turn));
    if (mode) begin ht=2200;vt=1125;ha=1920;va=1080;hs0=2008;hs1=2052;vs0=1084;vs1=1089;px=400;py=124;pw=1120;ph=832; end
    else begin ht=1650;vt=750;ha=1280;va=720;hs0=1390;hs1=1430;vs0=725;vs1=730;px=0;py=0;pw=1280;ph=720; end
    wpl=pw/(depth2?16:32);
    repeat(20) @(posedge mem_clk);
    @(negedge pix_clk) pix_reset=0; @(negedge mem_clk) mem_reset=0;
    wait(locked); repeat(3000) @(posedge pix_clk);
    if (served!=0) $fatal(1,"fetch while disabled");
    @(negedge mem_clk) enable=1;
    if ($test$plusargs("late")) begin
      while (y!=py+10) @(posedge pix_clk);
      late; $display("PASS scanout late lines mode=%0d",mode); $finish;
    end
    frame_end; served=0; compare=1; frame_end;
    if (checked!=pw*ph) $fatal(1,"checked %0d",checked);
    if (served!=wpl*ph) $fatal(1,"served %0d words",served);
    if (underrun) $fatal(1,"false underrun");
    // Move the picture at any time: each frame is entirely old or new.
    if ($test$plusargs("pan")) begin
      for (int k=0;k<4;k++) begin
        while (y!=(k*233)%va) @(posedge pix_clk); repeat($urandom(seed)%ht) @(posedge pix_clk);
        @(negedge mem_clk) base=$urandom(seed); frame_end;
      end
      if (underrun || checked!=5*pw*ph) $fatal(1,"panning: %0d pixels",checked);
      $display("PASS scanout panning mode=%0d",mode); $finish;
    end
    // Starve part of a frame: black whole lines, sticky flag, later recovery.
    compare=0; black_lines=0;
    while (y!=py+100) @(posedge pix_clk);
    stall=1; repeat(4*ht) @(posedge pix_clk); stall=0;
    repeat(3*ht) @(posedge pix_clk);
    if (!underrun) $fatal(1,"missed underrun");
    if (black_lines<2 || black_lines>5) $fatal(1,"%0d black lines",black_lines);
    frame_end; checked=0; compare=1;
    while (y!=py+60) @(posedge pix_clk);
    if (!underrun) $fatal(1,"underrun not sticky");
    compare=0;
    // Disable during a fetch, then restart cleanly.
    wait(req); @(negedge mem_clk) enable=0;
    repeat(400) @(negedge mem_clk);
    if (underrun || req) $fatal(1,"disable");
    served=0; repeat(2*ht) @(posedge pix_clk);
    if (served!=0) $fatal(1,"fetch after disable");
    @(negedge mem_clk) enable=1;
    frame_end; checked=0; compare=1;
    while (y!=py+60) @(posedge pix_clk);
    if (underrun || checked<59*pw) $fatal(1,"restart");
    $display("PASS scanout mode=%0d depth2=%0d",mode,depth2); $finish;
  end
endmodule
