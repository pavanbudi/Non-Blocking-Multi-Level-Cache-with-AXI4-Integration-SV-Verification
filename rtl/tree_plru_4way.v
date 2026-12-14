`timescale 1ns / 1ps
module tree_plru_4way #(
    parameter SETS       = 256,
    parameter INDEX_BITS = 8
)(
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  update_en,
    input  wire [INDEX_BITS-1:0] index,
    input  wire [3:0]            accessed_way,
    input  wire [3:0]            valid_bits,
    output reg  [3:0]            evict_way
);
    reg [2:0] plru_tree [0:SETS-1];
    integer i;

    wire [2:0] cur_tree  = plru_tree[index];
    wire       cur_node0 = cur_tree[0];
    wire       cur_node1 = cur_tree[1];
    wire       cur_node2 = cur_tree[2];

    always @(*) begin
        if (!valid_bits[0]) begin
            evict_way = 4'b0001;
        end else if (!valid_bits[1]) begin
            evict_way = 4'b0010;
        end else if (!valid_bits[2]) begin
            evict_way = 4'b0100;
        end else if (!valid_bits[3]) begin
            evict_way = 4'b1000;
        end else begin
            if (cur_node0 == 1'b0) begin
                evict_way = (cur_node1 == 1'b0) ? 4'b0001 : 4'b0010;
            end else begin
                evict_way = (cur_node2 == 1'b0) ? 4'b0100 : 4'b1000;
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < SETS; i = i + 1) begin
                plru_tree[i] <= 3'b000;
            end
        end else if (update_en) begin
            case (accessed_way)
                4'b0001: begin
                    plru_tree[index][0] <= 1'b1;
                    plru_tree[index][1] <= 1'b1;
                end
                4'b0010: begin
                    plru_tree[index][0] <= 1'b1;
                    plru_tree[index][1] <= 1'b0;
                end
                4'b0100: begin
                    plru_tree[index][0] <= 1'b0;
                    plru_tree[index][2] <= 1'b1;
                end
                4'b1000: begin
                    plru_tree[index][0] <= 1'b0;
                    plru_tree[index][2] <= 1'b0;
                end
                default: begin
                end
            endcase
        end
    end
endmodule
