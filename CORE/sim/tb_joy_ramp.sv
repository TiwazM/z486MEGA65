// z486 for MEGA65: the joystick ramp (CORE/vhdl/joy_ramp.vhd) on the game port (z486_MiSTer
// joystick.v as patched by tools/z486_sources.py: the analog input whenever it is off centre),
// wired as mega65.vhd does it: in Ramp mode the directions don't reach the game port. Count
// mode "6+256": an axis reads 6 + its position (0 left/up, 128 centre, 255 right/down) times.
//
// Checks: the digital positions with the ramp off; the ramp's times (half way after 175 ms,
// the end after 349 ms, 0.7 s slow), back to centre in 100 ms, a reversal through centre, Snap
// to centre, the Y axis and both at once, the ramp switched off on the way, the read count the
// way a game takes it; and 5000 random ticks against a model of the ramp. The millisecond tick
// comes every 4 clocks here. Run: CORE/sim/run_joy_ramp.sh (xsim).

`timescale 1ns / 1ps

module tb_joy_ramp;

   reg clk = 0;
   always #5 clk = ~clk;

   reg rst_n = 0;
   reg tick = 0, enable = 0, slow = 0, snap = 0;
   reg up = 0, down = 0, left = 0, right = 0;
   wire [15:0] ana;
   reg wr = 0, rd = 0;
   wire [7:0] rdata;
   integer errors = 0;

   joy_ramp u_ramp (
      .clk_i(clk), .tick_i(tick), .enable_i(enable), .slow_i(slow), .snap_i(snap),
      .up_i(up), .down_i(down), .left_i(left), .right_i(right), .ana_o(ana));

   wire [3:0] dirs = enable ? 4'd0 : {up, down, left, right};   // mega65.vhd main_joy_dirs

   joystick #(.CLOCK_RATE(64_000_000)) u_joy (
      .rst_n(rst_n), .clk(clk), .dig_1({10'd0, dirs}), .dig_2(14'd0), .ana_1(ana),
      .ana_2(16'd0), .mode(3'd1), .timed(2'd3), .dis(2'b10), .read(rd), .write(wr),
      .readdata(rdata));

   // the model: one tick of an axis, as joy_ramp.vhd
   function integer step(input integer p, input bit minus, input bit plus, input integer outw,
                         input bit sn);
      integer t;
      begin
         t = (minus && !plus) ? -1 : (plus && !minus) ? 1 : 0;
         if ((t >= 0 && p < 0) || (t <= 0 && p > 0)) begin
            if (sn) p = 0;
            else if (p > 0) p = (p > 328) ? p - 328 : 0;
            else p = (p < -328) ? p + 328 : 0;
         end else if (t == 1) p = (p > 32767 - outw) ? 32767 : p + outw;
         else if (t == -1) p = (p < -32768 + outw) ? -32768 : p - outw;
         step = p;
      end
   endfunction

   integer mx = 0, my = 0;                   // the model's positions

   task automatic do_tick;
      integer ow;
      begin
         ow = slow ? 47 : 94;
         if (enable) begin
            mx = step(mx, left, right, ow, snap);
            my = step(my, up, down, ow, snap);
         end else begin
            mx = 0; my = 0;
         end
         @(posedge clk) tick <= 1;
         @(posedge clk) tick <= 0;
         repeat (2) @(posedge clk);
      end
   endtask

   task automatic ticks(input integer n);
      repeat (n) do_tick();
   endtask

   // the axis counts after a write (6 + position): the mapper's values
   task automatic measure(output integer x, output integer y);
      begin
         @(posedge clk) wr <= 1;
         @(posedge clk) wr <= 0;
         repeat (8) @(posedge clk);
         x = u_joy.j1x;
         y = u_joy.j1y;
      end
   endtask

   // what the count should be: 6 + the position the game port takes
   function integer expect_count(input integer m, input bit lo, input bit hi);
      integer a;
      begin
         a = m >>> 8;                                       // the upper byte, signed
         if (enable && a != 0) expect_count = 6 + (a + 128);
         else if (enable) expect_count = 6 + 128;           // centre (ana 0: the d-pad, none)
         else expect_count = 6 + (lo ? 0 : hi ? 255 : 128);
      end
   endfunction

   task automatic check(input string what, input integer want_x, input integer want_y);
      integer x, y;
      begin
         measure(x, y);
         if (x !== want_x || y !== want_y) begin
            $display("FAIL  %s: X %0d Y %0d, want X %0d Y %0d", what, x, y, want_x, want_y);
            errors = errors + 1;
         end else
            $display("ok    %s: X %0d Y %0d", what, x, y);
      end
   endtask

   task automatic check_model(input string what);
      check(what, expect_count(mx, left, right), expect_count(my, up, down));
   endtask

   // a game's way: write, then count reads until the X bit drops
   task automatic count_reads(output integer n);
      begin
         @(posedge clk) wr <= 1;
         @(posedge clk) wr <= 0;
         repeat (8) @(posedge clk);
         n = 0;
         while (n < 2000) begin
            @(posedge clk) rd <= 1;
            @(posedge clk) rd <= 0;
            repeat (2) @(posedge clk);
            #1;                                // (the registered byte of this read)
            n = n + 1;
            if (rdata[0] == 1'b0) break;
         end
      end
   endtask

   integer i, x, y, n, k;
   bit [3:0] r;

   initial begin
      repeat (4) @(posedge clk);
      rst_n <= 1;
      repeat (4) @(posedge clk);

      // the ramp off: the stick's three positions per axis
      check("digital centre", 134, 134);
      right = 1; repeat (4) @(posedge clk);
      check("digital right", 261, 134);
      right = 0; left = 1; repeat (4) @(posedge clk);
      check("digital left", 6, 134);
      left = 0; up = 1; repeat (4) @(posedge clk);
      check("digital up", 134, 6);
      up = 0; down = 1; repeat (4) @(posedge clk);
      check("digital down", 134, 261);
      down = 0;

      // Ramp 0.35 s
      enable = 1; repeat (4) @(posedge clk);
      check("ramp on, centre", 134, 134);
      right = 1; repeat (4) @(posedge clk);
      check("right held, no tick yet: still centre", 134, 134);
      ticks(1);
      check_model("right 1 ms");
      ticks(174);
      check("right 175 ms: half way (6 + 128 + 64)", 198, 134);
      ticks(173);
      check_model("right 348 ms");
      ticks(1);
      check("right 349 ms: the end", 261, 134);
      ticks(100);
      check("right held on: stays at the end", 261, 134);
      count_reads(n);
      if (n != 261) begin $display("FAIL  reads at the end: %0d, want 261", n); errors++; end
      else $display("ok    reads at the end, counted as a game does: %0d", n);
      right = 0;
      ticks(50);
      check("released 50 ms: half way back (6 + 128 + 63)", 197, 134);
      ticks(50);
      check("released 100 ms: centre", 134, 134);
      count_reads(n);
      if (n != 134) begin $display("FAIL  reads at centre: %0d, want 134", n); errors++; end
      else $display("ok    reads at centre: %0d", n);

      // a reversal: back through centre at the return speed, then out at the ramp's
      right = 1; ticks(400); right = 0; left = 1;
      ticks(99);
      check_model("reversed 99 ms: still right of centre");
      ticks(1);
      check("reversed 100 ms: centre", 134, 134);
      ticks(175);
      check("reversed, left 175 ms (6 + 128 - 65)", 69, 134);
      ticks(200);
      check("left: the end", 6, 134);
      left = 0; ticks(100);
      check("left released 100 ms: centre", 134, 134);

      // Ramp 0.7 s
      slow = 1;
      right = 1; ticks(175);
      check("slow, right 175 ms (6 + 128 + 32)", 166, 134);
      ticks(523);
      check("slow, right 698 ms: the end", 261, 134);
      right = 0; ticks(100);
      check("slow, released 100 ms: centre", 134, 134);
      slow = 0;

      // Snap to centre
      snap = 1;
      right = 1; ticks(175); right = 0;
      ticks(1);
      check("snap: released, 1 ms later at centre", 134, 134);
      down = 1; ticks(175); down = 0; up = 1;
      ticks(1);
      check_model("snap: down reversed to up, centre at once");
      ticks(175);
      check("snap: then up 175 ms", 134, 69);
      up = 0; ticks(1);
      snap = 0;

      // the Y axis and both at once
      up = 1; right = 1; ticks(175);
      check("up and right 175 ms", 198, 69);
      up = 0; right = 0; ticks(100);
      check("both released: centre", 134, 134);
      down = 1; ticks(349);
      check("down: the end", 134, 261);
      down = 0; ticks(100);

      // off on the way: centre at once, then the directions again
      right = 1; ticks(175);
      enable = 0; repeat (4) @(posedge clk);
      check("ramp off with right held: digital right", 261, 134);
      right = 0; repeat (4) @(posedge clk);
      check("ramp off, released: centre", 134, 134);
      enable = 1; mx = 0; my = 0; repeat (4) @(posedge clk);

      // 5000 random ticks against the model
      k = 0;
      for (i = 0; i < 5000; i++) begin
         if ($urandom_range(0, 40) == 0) begin
            r = $urandom;
            {up, down, left, right} = r;
         end
         if ($urandom_range(0, 400) == 0) slow = !slow;
         if ($urandom_range(0, 600) == 0) snap = !snap;
         do_tick();
         if (ana !== {8'(my >>> 8), 8'(mx >>> 8)}) begin
            if (k < 5) $display("FAIL  random tick %0d: ana %h, model x %0d y %0d", i, ana, mx, my);
            k++;
         end
         if (i % 500 == 0) check_model($sformatf("random tick %0d", i));
      end
      if (k) begin errors = errors + k; $display("FAIL  random: %0d ticks off the model", k); end
      else $display("ok    5000 random ticks: the ramp's output = the model's every tick");

      if (errors == 0) $display("PASS: all checks");
      else $display("FAILED: %0d errors", errors);
      $finish;
   end

endmodule
