// tb_i2c_bus_wait.v - START while another master owns the bus
// Author: B. Srishanth Reddy
// Master A holds the bus. Master B is then asked to START. B must not drive
// START while A still owns the bus. After A sends STOP, B must start cleanly
// and finish its own transfer. A repeated START while B owns the bus must
// still be issued.
`timescale 1ns/1ps
module tb_i2c_bus_wait;
    reg clk = 0, rst_n = 0;
    always #10 clk = ~clk;
    tri1 scl, sda;
    wire a_scl, a_sda, b_scl, b_sda, s_scl, s_sda;
    assign scl = a_scl ? 1'b0 : 1'bz;  assign sda = a_sda ? 1'b0 : 1'bz;
    assign scl = b_scl ? 1'b0 : 1'bz;  assign sda = b_sda ? 1'b0 : 1'bz;
    assign scl = s_scl ? 1'b0 : 1'bz;  assign sda = s_sda ? 1'b0 : 1'bz;

    reg av=0, as=0, ap=0, aw=0; reg [7:0] ad=0;
    reg bv=0, bs=0, bp=0, bw=0, br=0; reg [7:0] bd=0;
    wire a_done, a_busy, a_busbusy, b_done, b_busy, b_busbusy, b_arb, b_nack;
    wire [7:0] b_rx;
    reg [3:0] dbg = 0;
    wire [7:0] d50;

    i2c_master m_a (.clk(clk), .rst_n(rst_n), .prescale(16'd30), .cmd_valid(av), .cmd_start(as),
        .cmd_stop(ap), .cmd_read(1'b0), .cmd_write(aw), .cmd_nack(1'b0), .tx_data(ad), .rx_data(),
        .rx_nack(), .done(a_done), .arb_lost(), .busy(a_busy), .bus_busy(a_busbusy),
        .scl_i(scl), .sda_i(sda), .scl_oe(a_scl), .sda_oe(a_sda));
    i2c_master m_b (.clk(clk), .rst_n(rst_n), .prescale(16'd30), .cmd_valid(bv), .cmd_start(bs),
        .cmd_stop(bp), .cmd_read(br), .cmd_write(bw), .cmd_nack(1'b0), .tx_data(bd), .rx_data(b_rx),
        .rx_nack(b_nack), .done(b_done), .arb_lost(b_arb), .busy(b_busy), .bus_busy(b_busbusy),
        .scl_i(scl), .sda_i(sda), .scl_oe(b_scl), .sda_oe(b_sda));
    i2c_slave s50 (.clk(clk), .rst_n(rst_n), .own_addr(10'h050), .addr10_en(1'b0), .stretch_en(1'b0),
        .stretch_cycles(16'd0), .scl_i(scl), .sda_i(sda), .scl_oe(s_scl), .sda_oe(s_sda),
        .addressed(), .wr_strobe(), .dbg_addr(dbg), .dbg_data(d50));

    integer errors = 0, checks = 0;
    integer b_drove_while_a = 0;
    integer b_started_while_a = 0;
    integer b_start_after_stop = 0;
    integer a_owns = 0;
    integer saw_stop = 0;
    reg scl_d = 1, sda_d = 1;
    reg [1:0] m_b_st_d = 0;
    always @(posedge clk) m_b_st_d <= m_b.st;

    always @(posedge clk) begin
        scl_d <= scl;
        sda_d <= sda;
    end
    // START: SDA falls while SCL is high.
    wire start_cond = scl & scl_d & sda_d & ~sda;
    always @(posedge clk) begin
        if (rst_n && a_owns && !saw_stop && (b_scl || b_sda))
            b_drove_while_a = b_drove_while_a + 1;
        if (rst_n && a_owns && !saw_stop && m_b.st == 2'd1)
            b_started_while_a = b_started_while_a + 1;
        // B may start as soon as the STOP condition frees the bus, which is
        // before A's STOP command raises done. Count B entering START after
        // that STOP condition.
        if (rst_n && m_a.stop_seen)
            saw_stop = 1;
        if (rst_n && m_b.st == 2'd1 && m_b_st_d != 2'd1 && saw_stop)
            b_start_after_stop = b_start_after_stop + 1;
    end

    task check(input c, input [8*80-1:0] m);
        begin checks = checks + 1; if (!c) begin errors = errors + 1; $display("  [FAIL] %0s (t=%0t)", m, $time); end end
    endtask

    task acmd(input s, input p, input w, input [7:0] d);
        begin @(posedge clk); as<=s; ap<=p; aw<=w; ad<=d; av<=1; @(posedge clk); av<=0; @(posedge a_done); @(posedge clk); end
    endtask

    initial begin
        $timeformat(-9, 0, " ns", 10);
        $dumpfile("waves/tb_i2c_bus_wait.vcd");
        $dumpvars(0, tb_i2c_bus_wait);
        repeat (5) @(posedge clk); rst_n = 1; repeat (5) @(posedge clk);

        // A starts a transfer and keeps the bus (no STOP).
        acmd(1, 0, 1, 8'hA0);   // START + write address 0x50
        a_owns = 1;
        check(a_busbusy == 1'b1, "bus is busy while master A owns it");
        acmd(0, 0, 1, 8'h01);   // pointer, still no STOP

        // B asks for START while A owns the bus.
        @(posedge clk); bs<=1; bp<=0; bw<=1; br<=0; bd<=8'hA0; bv<=1;
        @(posedge clk); bv<=0;
        repeat (80) @(posedge clk);
        check(b_started_while_a == 0, "master B must not enter START while master A owns the bus");
        check(b_drove_while_a == 0, "master B must not drive SCL or SDA while master A owns the bus");
        check(b_busy == 1'b1, "master B stays busy while it waits for the bus");
        check(b_done == 1'b0, "master B must not finish before the bus is free");

        // A releases the bus with STOP.
        acmd(0, 1, 1, 8'h5A);
        a_owns = 0;
        check(saw_stop == 1, "master A STOP was seen on the bus");

        // B should now start and complete.
        begin : wait_b
            integer n;
            n = 0;
            while (!b_done && n < 20000) begin
                @(posedge clk);
                n = n + 1;
            end
            check(b_done == 1'b1, "master B finishes after the bus becomes free");
        end
        check(b_start_after_stop >= 1, "master B issues START after master A STOP");
        check(b_arb == 1'b0, "master B did not lose arbitration");
        check(b_nack == 1'b0, "slave ACKed master B address");

        // B still owns the bus if it did not send STOP. Send a repeated START.
        // The previous command was START+WRITE without STOP, so B owns the bus.
        check(b_busbusy == 1'b1, "bus stays busy because master B did not send STOP");
        @(posedge clk); bs<=1; bp<=0; bw<=0; br<=1; bd<=8'h00; bv<=1;
        @(posedge clk); bv<=0;
        begin : wait_rs
            integer n;
            n = 0;
            while (!b_done && n < 20000) begin
                @(posedge clk);
                n = n + 1;
            end
            check(b_done == 1'b1, "repeated START while master B owns the bus completes");
        end
        // finish with STOP
        @(posedge clk); bs<=0; bp<=1; bw<=0; br<=0; bv<=1;
        @(posedge clk); bv<=0;
        begin : wait_stop
            integer n;
            n = 0;
            while (!b_done && n < 20000) begin
                @(posedge clk);
                n = n + 1;
            end
        end
        repeat (8) @(posedge clk);
        check(!b_busbusy, "bus free after master B STOP");

        $display("-----------------------------------------");
        $display("tb_i2c_bus_wait SUMMARY: %0d checks, %0d failed", checks, errors);
        if (errors == 0) $display("RESULT: ALL TESTS PASSED");
        else             $display("RESULT: FAILED");
        $finish;
    end

    initial begin
        #5_000_000;
        $display("RESULT: FAILED");
        $fatal(1, "tb_i2c_bus_wait timeout");
    end
endmodule
