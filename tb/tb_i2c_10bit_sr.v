// tb_i2c_10bit_sr.v - 10-bit slave: matched10 after a repeated START to another device
// Author: B. Srishanth Reddy
// A 10-bit slave remembers that it was addressed (matched10) so it can answer the
// read header after a repeated START. If a repeated START instead addresses another
// device, that memory must be cleared, otherwise this slave ACKs a read header meant
// for the other device. A bit-bang master drives the bus, and a 7-bit slave on the
// same bus checks that 7-bit mode is not affected.
`timescale 1ns/1ps
module tb_i2c_10bit_sr;
    reg clk = 0, rst_n = 0;
    always #10 clk = ~clk;                     // 50 MHz

    tri1 scl, sda;
    reg m_scl = 1, m_sda = 1;                  // bit-bang master, 1 = released
    assign scl = m_scl ? 1'bz : 1'b0;
    assign sda = m_sda ? 1'bz : 1'b0;

    wire s10_scl_oe, s10_sda_oe, s7_scl_oe, s7_sda_oe;
    wire s10_addr, s7_addr;
    assign scl = s10_scl_oe ? 1'b0 : 1'bz;  assign sda = s10_sda_oe ? 1'b0 : 1'bz;
    assign scl = s7_scl_oe  ? 1'b0 : 1'bz;  assign sda = s7_sda_oe  ? 1'b0 : 1'bz;

    reg [3:0] dbg = 0;
    wire [7:0] d10, d7;
    i2c_slave u_s10 (.clk(clk), .rst_n(rst_n), .own_addr(10'h2A5), .addr10_en(1'b1),
        .stretch_en(1'b0), .stretch_cycles(16'd0), .scl_i(scl), .sda_i(sda),
        .scl_oe(s10_scl_oe), .sda_oe(s10_sda_oe), .addressed(s10_addr), .wr_strobe(),
        .dbg_addr(dbg), .dbg_data(d10));
    i2c_slave u_s7 (.clk(clk), .rst_n(rst_n), .own_addr(10'h050), .addr10_en(1'b0),
        .stretch_en(1'b0), .stretch_cycles(16'd0), .scl_i(scl), .sda_i(sda),
        .scl_oe(s7_scl_oe), .sda_oe(s7_sda_oe), .addressed(s7_addr), .wr_strobe(),
        .dbg_addr(dbg), .dbg_data(d7));

    integer pass_count = 0, fail_count = 0;
    task check(input cond, input [8*80-1:0] msg);
        begin
            if (cond) pass_count = pass_count + 1;
            else begin fail_count = fail_count + 1; $display("FAIL [%0t] %0s", $time, msg); end
        end
    endtask

    localparam Q = 1250;                       // quarter bit, 200 kHz
    reg ack;
    reg [7:0] rbyte;
    integer i;

    task start_c; begin m_sda = 1; m_scl = 1; #Q; m_sda = 0; #Q; m_scl = 0; #Q; end endtask
    task stop_c;  begin m_sda = 0; #Q; m_scl = 1; #Q; m_sda = 1; #Q; end endtask

    task send_byte(input [7:0] b);
        begin
            for (i = 7; i >= 0; i = i - 1) begin
                m_sda = b[i]; #Q; m_scl = 1; #(2*Q); m_scl = 0; #Q;
            end
            m_sda = 1; #Q; m_scl = 1; #Q; ack = ~sda; #Q; m_scl = 0; #Q;
        end
    endtask

    // read one byte, master ACKs unless last
    task read_byte(input last);
        begin
            rbyte = 0;
            for (i = 7; i >= 0; i = i - 1) begin
                m_sda = 1; #Q; m_scl = 1; #Q; rbyte[i] = sda; #Q; m_scl = 0; #Q;
            end
            m_sda = last; #Q; m_scl = 1; #(2*Q); m_scl = 0; m_sda = 1; #Q;
        end
    endtask

    // 10-bit own address 0x2A5: header write F4, header read F5, low byte A5
    task addr_own_10bit_write;
        begin
            start_c;
            send_byte(8'hF4); check(ack, "own 10-bit header write should be ACKed");
            send_byte(8'hA5); check(ack, "own 10-bit low byte should be ACKed");
        end
    endtask

    initial begin
        rst_n = 0; #100; rst_n = 1; #100;

        // preload 10-bit slave registers 0 and 1 through a normal write
        addr_own_10bit_write();
        send_byte(8'h00); send_byte(8'h5A); send_byte(8'hC3);
        stop_c; #2000;
        dbg = 0; #1; check(d10 == 8'h5A, "setup: reg[0] = 5A");

        // ---- 1. normal 10-bit read with repeated START still works ----
        addr_own_10bit_write();
        send_byte(8'h00);
        start_c; send_byte(8'hF5);
        check(ack, "normal 10-bit read header after Sr should be ACKed");
        read_byte(1);
        check(rbyte == 8'h5A, "normal 10-bit read should return reg[0]");
        stop_c; #2000;

        // ---- 2. Sr, other 7-bit device write (0x30 W), Sr, 10-bit read header ----
        addr_own_10bit_write();
        send_byte(8'h00);
        start_c; send_byte(8'h60); check(!ack, "other 7-bit address 0x30 should not be ACKed by us");
        start_c; send_byte(8'hF5);
        check(!ack, "10-bit read header after addressing another 7-bit device must not be ACKed");
        check(!s10_addr, "slave should not be addressed by a read header meant for another device");
        stop_c; #2000;

        // ---- 3. Sr, other 10-bit device with same top bits (0x2A6), Sr, read header ----
        addr_own_10bit_write();
        send_byte(8'h00);
        start_c; send_byte(8'hF4); send_byte(8'hA6);
        check(!ack, "low byte A6 of the other 10-bit device should not be ACKed");
        start_c; send_byte(8'hF5);
        check(!ack, "10-bit read header meant for 0x2A6 must not be ACKed");
        stop_c; #2000;

        // ---- 4. Sr, other 10-bit device with different top bits, Sr, its read header ----
        addr_own_10bit_write();
        start_c; send_byte(8'hF0); send_byte(8'hA5);
        start_c; send_byte(8'hF1);
        check(!ack, "read header F1 of another 10-bit device must not be ACKed");
        stop_c; #2000;

        // ---- 5. after the other device, addressing ourselves again works ----
        addr_own_10bit_write();
        send_byte(8'h01);
        start_c; send_byte(8'h60);
        start_c; send_byte(8'hF4); check(ack, "own header write after another device should be ACKed");
        send_byte(8'hA5); check(ack, "own low byte after another device should be ACKed");
        start_c; send_byte(8'hF5);
        check(ack, "own read header after being addressed again should be ACKed");
        read_byte(1);
        check(rbyte == 8'hC3, "read after being addressed again should return reg[1]");
        stop_c; #2000;

        // ---- 6. STOP clears matched10 (unchanged behaviour) ----
        addr_own_10bit_write();
        stop_c; #2000;
        start_c; send_byte(8'hF5);
        check(!ack, "read header after STOP without a write should not be ACKed");
        stop_c; #2000;

        // ---- 7. 7-bit slave: write, Sr, other address, Sr, own read ----
        start_c; send_byte(8'hA0); check(ack, "7-bit slave address 0x50 W should be ACKed");
        send_byte(8'h00); send_byte(8'h77);
        start_c; send_byte(8'h60);
        start_c; send_byte(8'hA1);
        check(ack, "7-bit slave should still ACK its own read address after Sr");
        read_byte(1);
        stop_c; #2000;
        dbg = 0; #1; check(d7 == 8'h77, "7-bit slave reg[0] = 77");

        $display("-----------------------------------------");
        $display("tb_i2c_10bit_sr SUMMARY: %0d passed, %0d failed", pass_count, fail_count);
        if (fail_count == 0) $display("RESULT: ALL TESTS PASSED");
        else                 $display("RESULT: FAILED");
        $finish;
    end

    initial begin
        #5_000_000;
        $display("RESULT: FAILED (timeout)");
        $finish;
    end
endmodule
