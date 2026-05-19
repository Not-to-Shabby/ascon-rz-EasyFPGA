module demo_controller(
    input clk,
    input reset,
    input [7:0] scan_code,
    input scan_valid,
    input ascon_ready,
    input ascon_valid,
    output reg start_encrypt,
    output reg start_hash,
    output reg [63:0] plaintext,
    output reg [1:0] mode_select,
    output reg [7:0] vga_char,
    output reg vga_update
);

typedef enum {
    IDLE,
    WAIT_E,
    WAIT_H,
    INPUT_PLAINTEXT,
    ENCRYPTING,
    INPUT_HASH,
    HASHING,
    DISPLAY_RESULT
} state_t;

state_t state;
reg [7:0] input_buffer [0:7];
reg [2:0] char_count;

always @(posedge clk or posedge reset) begin
    if (reset) begin
        state <= IDLE;
        start_encrypt <= 0;
        start_hash <= 0;
        char_count <= 0;
        mode_select <= 2'b00;
        vga_update <= 0;
    end else begin
        vga_update <= 0;
        case (state)
            IDLE: begin
                vga_char <= "S"; // "Select Mode"
                vga_update <= 1;
                if (scan_valid) begin
                    case (scan_code)
                        8'h24: state <= WAIT_E; // 'E' pressed
                        8'h33: state <= WAIT_H; // 'H' pressed
                    endcase
                end
            end
            
            WAIT_E: begin
                mode_select <= 2'b00; // AEAD mode
                vga_char <= "E"; // "Enter Plaintext"
                vga_update <= 1;
                state <= INPUT_PLAINTEXT;
            end
            
            INPUT_PLAINTEXT: begin
                if (scan_valid && char_count < 8) begin
                    input_buffer[char_count] <= scan_code;
                    char_count <= char_count + 1;
                    if (char_count == 7) begin
                        // Start encryption
                        plaintext <= {input_buffer[0], input_buffer[1], input_buffer[2], input_buffer[3],
                                     input_buffer[4], input_buffer[5], input_buffer[6], scan_code};
                        start_encrypt <= 1;
                        state <= ENCRYPTING;
                    end
                end
            end
            
            ENCRYPTING: begin
                start_encrypt <= 0;
                if (ascon_valid) begin
                    state <= DISPLAY_RESULT;
                end
            end

            WAIT_H: begin
                mode_select <= 2'b10; // Hash mode
                vga_char <= "H"; // "Enter Hash"
                vga_update <= 1;
                state <= INPUT_HASH;
            end
            
            INPUT_HASH: begin
                if (scan_valid && char_count < 8) begin
                    input_buffer[char_count] <= scan_code;
                    char_count <= char_count + 1;
                    if (char_count == 7) begin
                        plaintext <= {input_buffer[0], input_buffer[1], input_buffer[2], input_buffer[3],
                                     input_buffer[4], input_buffer[5], input_buffer[6], scan_code};
                        start_hash <= 1;
                        state <= HASHING;
                    end
                end
            end
            
            HASHING: begin
                start_hash <= 0;
                if (ascon_valid) begin
                    state <= DISPLAY_RESULT;
                end
            end

            DISPLAY_RESULT: begin
                vga_char <= "D";
                vga_update <= 1;
                // Wait for reset to go back to IDLE
            end
        endcase
    end
end

endmodule
