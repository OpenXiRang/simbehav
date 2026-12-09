package SimBehavTechTb;

import RegIf::*;
import Pad::*;
import TechAbi::*;
import SimBehavTech::*;

(* synthesize *)
module mkSimBehavTechTb(Empty);
  TechSramIfc#(8, 32) sram <- mkSimBehavSram(16);
  TechPadIfc#(4)      pad  <- mkSimBehavPad;
  TechClkIfc          clk  <- mkSimBehavClk(2);
  TechPwrIfc          pwr  <- mkSimBehavPwr;
  TechPhyIfc          phy  <- mkSimBehavPhy;

  Reg#(Bit#(4)) st <- mkReg(0);

  rule drive;
    PadCtl#(4) pctl = (interface PadCtl;
      method Bit#(4) ie      = 4'hF;
      method Bit#(4) oe      = 4'h3;
      method Bit#(4) od      = 0;
      method Bit#(4) pu      = 4'h4;
      method Bit#(4) pd      = 0;
      method Bit#(4) schmitt = 0;
      method Bit#(8) ds      = 0;
      method Bit#(4) analog  = 0;
    endinterface);
    pad.drive(pctl, 4'h5);
    clk.setDiv(4, False);
    pwr.ctrl(True, False, False);
    phy.laneCtrl(True, True, 0);

    if (st == 0)
      sram.req(True, TechSramReq { addr: 8'h03, write: True, wdata: 32'hCAFE_5A5A, wstrb: 4'hF });
    else if (st == 1)
      sram.req(True, TechSramReq { addr: 8'h03, write: False, wdata: 0, wstrb: 0 });
    else
      sram.req(False, unpack(0));
  endrule

  rule step;
    if (st == 2) begin
      if (!sram.rvalid || sram.rdata != 32'hCAFE_5A5A) begin
        $display("FAIL SimBehav Sram mismatch rdata=%h", sram.rdata);
        $finish(1);
      end
      if (pad.padIn != 4'h5) begin
        $display("FAIL SimBehav Pad padIn=%h", pad.padIn);
        $finish(1);
      end
      if (!clk.locked || clk.curDiv != 4 || !pwr.pwrAck || !phy.linkUp) begin
        $display("FAIL SimBehav Clk/Pwr/Phy check");
        $finish(1);
      end
      $display("PASS SimBehavTechTb: TechAbi sockets verified");
      $finish(0);
    end
    st <= st + 1;
  endrule
endmodule

endpackage
