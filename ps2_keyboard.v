module ps2_keyboard(
    input clk,           // 50MHz system clock
    input reset,
    input ps2_clk,       // PS/2 clock from keyboard
    input ps2_data,      // PS/2 data from keyboard
    output [7:0] scan_code,
    output valid
);

// ============================================================
// 1. Three-stage synchronizer for PS/2 clock & data
//    (metastability protection for async external signals)
// ============================================================
reg ps2_clk_r0, ps2_clk_r1, ps2_clk_r2;
reg ps2_data_r0, ps2_data_r1;
always @(posedge clk) begin
    ps2_clk_r0  <= ps2_clk;
    ps2_clk_r1  <= ps2_clk_r0;
    ps2_clk_r2  <= ps2_clk_r1;
    ps2_data_r0 <= ps2_data;
    ps2_data_r1 <= ps2_data_r0;
end

// ============================================================
// 2. Debounce filter on PS/2 clock
//    PS/2 clock runs at 10-16.7 kHz. At 50MHz that's ~3000-5000
//    system clocks per PS/2 half-period. We require the signal to
//    be stable for 8 consecutive samples before accepting a change.
// ============================================================
reg [7:0] debounce_cnt = 0;
reg       ps2_clk_clean = 1'b1;
reg       ps2_clk_prev  = 1'b1;

always @(posedge clk) begin
    if (ps2_clk_r2 != ps2_clk_clean) begin
        debounce_cnt <= debounce_cnt + 1;
        if (debounce_cnt == 8'd255) begin
            ps2_clk_clean <= ps2_clk_r2;
            debounce_cnt  <= 0;
        end
    end else begin
        debounce_cnt <= 0;
    end
    ps2_clk_prev <= ps2_clk_clean;
end

// Falling edge of debounced, synchronized PS/2 clock
wire ps2_clk_falling = ps2_clk_prev & ~ps2_clk_clean;

// ============================================================
// 3. Shift register with timeout
//    PS/2 frame: 1 start + 8 data + 1 parity + 1 stop = 11 bits
//    Timeout: if no falling edge for ~1ms (50000 clocks), reset
// ============================================================
reg [10:0] shift_reg;
reg [3:0]  bit_count;
reg [15:0] timeout_cnt;
reg [7:0]  raw_code;
reg        raw_valid;

always @(posedge clk or posedge reset) begin
    if (reset) begin
        shift_reg   <= 11'b0;
        bit_count   <= 4'b0;
        raw_code    <= 8'b0;
        raw_valid   <= 1'b0;
        timeout_cnt <= 16'b0;
    end else begin
        raw_valid <= 1'b0;  // default: one-cycle pulse

        if (bit_count != 0) begin
            timeout_cnt <= timeout_cnt + 1;
            if (timeout_cnt == 16'd50000) begin
                // Timeout — incomplete frame, reset receiver
                bit_count   <= 4'b0;
                timeout_cnt <= 16'b0;
            end
        end

        if (ps2_clk_falling) begin
            timeout_cnt <= 16'b0;
            if (bit_count == 4'd10) begin
                // 11th falling edge: stop bit. Frame complete.
                // Validate: start bit must be 0, stop bit must be 1
                // After 10 shifts: [1]=start, [9:2]=d7..d0, [10]=parity
                if (shift_reg[1] == 1'b0 && ps2_data_r1 == 1'b1) begin
                    raw_code  <= shift_reg[9:2];
                    raw_valid <= 1'b1;
                end
                bit_count <= 4'b0;
            end else begin
                shift_reg <= {ps2_data_r1, shift_reg[10:1]};
                bit_count <= bit_count + 1;
            end
        end
    end
end

// ============================================================
// 4. Break code filter
//    PS/2 keyboards send 0xF0 before the scan code on key RELEASE.
//    We only want MAKE codes (key press), not break codes.
//    Also filter out 0xE0 extended key prefix (arrow keys etc.)
// ============================================================
reg        is_break   = 1'b0;
reg        is_extend  = 1'b0;
reg [7:0]  scan_code_reg = 8'b0;
reg        valid_reg  = 1'b0;

always @(posedge clk or posedge reset) begin
    if (reset) begin
        is_break      <= 1'b0;
        is_extend     <= 1'b0;
        scan_code_reg <= 8'b0;
        valid_reg     <= 1'b0;
    end else begin
        valid_reg <= 1'b0;  // default: one-cycle pulse

        if (raw_valid) begin
            if (raw_code == 8'hF0) begin
                // Next byte is a break (release) code — flag it
                is_break <= 1'b1;
            end else if (raw_code == 8'hE0) begin
                // Extended key prefix — flag it
                is_extend <= 1'b1;
            end else begin
                if (!is_break && !is_extend) begin
                    // MAKE code for a standard key — output it
                    scan_code_reg <= raw_code;
                    valid_reg     <= 1'b1;
                end
                // Clear flags after consuming the actual scan code
                is_break  <= 1'b0;
                is_extend <= 1'b0;
            end
        end
    end
end

assign scan_code = scan_code_reg;
assign valid     = valid_reg;

endmodule
