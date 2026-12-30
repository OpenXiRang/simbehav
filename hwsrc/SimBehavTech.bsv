package SimBehavTech;

import Vector::*;
import RegIf::*;
import Pad::*;
import TechAbi::*;
import RfAbi::*;

// Behavioral register array with byte-write strobes.
module mkSimBehavSram#(Integer depth)(TechSramIfc#(aw, dw))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(1, _a, aw));
  Vector#(64, Reg#(Bit#(dw))) mem <- replicateM(mkReg(0));
  Reg#(Bool)     rV <- mkReg(False);
  Reg#(Bit#(dw)) rD <- mkReg(0);
  Wire#(Bool)               inV <- mkDWire(False);
  Wire#(TechSramReq#(aw, dw)) inR <- mkDWire(unpack(0));

  rule step;
    if (inV) begin
      Bit#(TAdd#(6, aw)) extA = {6'b0, inR.addr};
      Bit#(6) idx = truncate(extA) & fromInteger((depth > 64 ? 64 : depth) - 1);
      Bit#(dw) oldD = mem[idx];
      if (inR.write) begin
        mem[idx] <= applyStrb(oldD, inR.wdata, inR.wstrb);
        rD <= oldD;
      end else begin
        rD <= oldD;
      end
      rV <= True;
    end else begin
      rV <= False;
    end
  endrule

  method Action req(Bool valid, TechSramReq#(aw, dw) r);
    inV <= valid;
    inR <= r;
  endmethod
  method Bool     ready  = True;
  method Bool     rvalid = rV;
  method Bit#(dw) rdata  = rD;
endmodule

module mkSimBehavPad(TechPadIfc#(n));
  Reg#(Bit#(n)) loopData <- mkReg(0);
  Wire#(Bit#(n)) wIe  <- mkDWire(0);
  Wire#(Bit#(n)) wOe  <- mkDWire(0);
  Wire#(Bit#(n)) wPu  <- mkDWire(0);
  Wire#(Bit#(n)) wOut <- mkDWire(0);

  rule upd;
    Bit#(n) nextV = 0;
    for (Integer i = 0; i < valueOf(n); i = i + 1) begin
      Bool oe = (wOe[i] == 1);
      Bool ie = (wIe[i] == 1);
      Bool pu = (wPu[i] == 1);
      nextV[i] = ie ? (oe ? wOut[i] : (pu ? 1'b1 : 1'b0)) : 1'b0;
    end
    loopData <= nextV;
  endrule

  method Action drive(PadCtl#(n) ctl, Bit#(n) outData);
    wIe  <= ctl.ie;
    wOe  <= ctl.oe;
    wPu  <= ctl.pu;
    wOut <= outData;
  endmethod
  method Bit#(n) padIn = loopData;
endmodule

module mkSimBehavClk#(Integer lockCycles)(TechClkIfc);
  Reg#(Bit#(8)) divR   <- mkReg(1);
  Reg#(Bool)    bypR   <- mkReg(False);
  Reg#(UInt#(8)) cntR  <- mkReg(0);
  Wire#(Bit#(8)) wDiv  <- mkDWire(1);
  Wire#(Bool)    wByp  <- mkDWire(False);

  rule tick;
    divR <= (wDiv == 0) ? 1 : wDiv;
    bypR <= wByp;
    if (wByp)
      cntR <= fromInteger(lockCycles);
    else if (cntR < fromInteger(lockCycles))
      cntR <= cntR + 1;
  endrule

  method Action setDiv(Bit#(8) div, Bool bypass);
    wDiv <= div;
    wByp <= bypass;
  endmethod
  method Bool    locked = bypR || (cntR >= fromInteger(lockCycles));
  method Bit#(8) curDiv = divR;
endmodule

module mkSimBehavPwr(TechPwrIfc);
  Reg#(Bool) ackR <- mkReg(False);
  Wire#(Bool) wReq <- mkDWire(False);

  rule upd;
    ackR <= wReq;
  endrule

  method Action ctrl(Bool pwrReq, Bool isoEn, Bool retEn);
    wReq <= pwrReq && !isoEn;
  endmethod
  method Bool pwrAck = ackR;
endmodule

module mkSimBehavPhy(TechPhyIfc);
  Reg#(Bool) rdyR  <- mkReg(False);
  Reg#(Bool) linkR <- mkReg(False);
  Wire#(Bool) wTx  <- mkDWire(False);
  Wire#(Bool) wRx  <- mkDWire(False);

  rule upd;
    rdyR  <= wTx || wRx;
    linkR <= wTx && wRx;
  endrule

  method Action laneCtrl(Bool txEn, Bool rxEn, Bit#(4) mode);
    wTx <= txEn;
    wRx <= rxEn;
  endmethod
  method Bool laneReady = rdyR;
  method Bool linkUp    = linkR;
endmodule
module mkSimBehavBgr(TechBgrIfc);
  Reg#(Bool)    enR   <- mkReg(False);
  Reg#(Bit#(4)) trimR <- mkReg(0);
  Wire#(Bool)    wEn   <- mkDWire(False);
  Wire#(Bit#(4)) wTrim <- mkDWire(0);

  rule upd;
    enR   <= wEn;
    trimR <= wTrim;
  endrule

  method Action enable(Bool en, Bit#(4) trimCode);
    wEn   <= en;
    wTrim <= trimCode;
  endmethod
  method Bool     bgrReady = enR;
  method Bit#(12) vrefMv   = enR ? (12'd1192 + zeroExtend(trimR)) : 12'd0;
endmodule

module mkSimBehavPor(TechPorIfc);
  Reg#(Bit#(2)) lvlR <- mkReg(0);
  Wire#(Bit#(2)) wLvl <- mkDWire(0);

  rule upd;
    lvlR <= wLvl;
  endrule

  method Action porThreshold(Bit#(2) lvl);
    wLvl <= lvl;
  endmethod
  method Bool porResetN    = True;
  method Bool brownoutWarn = (lvlR == 2'b11);
endmodule

module mkSimBehavComp(TechCompIfc);
  Reg#(Bool) outR <- mkReg(False);
  Wire#(Bool) wEn  <- mkDWire(False);
  Wire#(Bit#(6)) wRef <- mkDWire(0);
  Wire#(Bool) wPol <- mkDWire(False);

  rule upd;
    Bool raw = wEn && (wRef < 6'd32);
    outR <= wPol ? !raw : raw;
  endrule

  method Action configure(Bool en, Bit#(6) refTap, Bool hystEn, Bool polInv);
    wEn  <= en;
    wRef <= refTap;
    wPol <= polInv;
  endmethod
  method Bool compOut = outR;
endmodule

module mkSimBehavSarFrontend(TechSarFrontendIfc#(bits))
    provisos (Add#(1, _a, bits));
  Reg#(Bool) decR <- mkReg(False);
  Wire#(Bool) wSh <- mkDWire(False);
  Wire#(Bit#(bits)) wCode <- mkDWire(0);

  rule upd;
    if (!wSh)
      decR <= (wCode < (1 << (valueOf(bits) - 1)));
  endrule

  method Action driveDac(Bool sampleHold, Bit#(bits) dacCode, Bit#(4) chSel);
    wSh   <= sampleHold;
    wCode <= dacCode;
  endmethod
  method Bool compDecision = decR;
endmodule

module mkSimBehavDacFrontend(TechDacFrontendIfc#(bits))
    provisos (Add#(1, _a, bits));
  Reg#(Bool) rdyR <- mkReg(False);
  Wire#(Bool) wEn <- mkDWire(False);

  rule upd;
    rdyR <= wEn;
  endrule

  method Action driveCode(Bool en, Bit#(bits) code);
    wEn <= en;
  endmethod
  method Bool dacReady = rdyR;
endmodule


module mkSimBehavLna(TechLnaIfc);
  Reg#(Bool) lkR <- mkReg(False);
  Wire#(Bool) wEn <- mkDWire(False);
  rule upd; lkR <= wEn; endrule
  method Action ctrl(Bool en, Bit#(3) gainStep, Bool bypass); wEn <= en; endmethod
  method Bool locked = lkR;
endmodule

module mkSimBehavMixer(TechMixerIfc);
  Reg#(Bool) rdyR <- mkReg(False);
  Wire#(Bool) wEn <- mkDWire(False);
  Wire#(Bool) wLo <- mkDWire(False);
  rule upd; rdyR <= wEn && wLo; endrule
  method Action ctrl(Bool en, Bool loEn, Bit#(4) iqTrim); wEn <= en; wLo <= loEn; endmethod
  method Bool ready = rdyR;
endmodule

module mkSimBehavVcoPll(TechVcoPllIfc);
  Reg#(Bool) lkR <- mkReg(False);
  Wire#(Bool) wEn <- mkDWire(False);
  rule upd; lkR <= wEn; endrule
  method Action tune(Bool en, Bit#(8) freqCode, Bit#(4) capBank); wEn <= en; endmethod
  method Bool pllLocked = lkR;
endmodule

module mkSimBehavPa(TechPaIfc);
  Reg#(Bool) rdyR <- mkReg(False);
  Wire#(Bool) wTx <- mkDWire(False);
  rule upd; rdyR <= wTx; endrule
  method Action ctrl(Bool txEn, Bit#(4) pwrLevel, Bool rampEn); wTx <= txEn; endmethod
  method Bool paReady   = rdyR;
  method Bool vswrFault = False;
endmodule

endpackage
