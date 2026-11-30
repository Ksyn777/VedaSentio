// VedaSentio R0 - mm. Prototype; measure actual parts before production.
// Export base and lid separately. Lid's outside face lies on print bed.
profile = "door"; // [door,sos,flood,smoke,co,gas,aa]
part = "base"; // [base,lid,coupon]
wall = 2.4; floor_t = 2.4; lid_t = 3;
pilot = 2.6; clearance = 3.4; button_d = 22.5;
board_w = profile == "aa" ? 58 : 30;
usb_w = 16; cable_w = 10;
$fn = 48;
size = profile == "door" ? [90,56,30] : profile == "sos" ? [132,76,48] : profile == "flood" ? [104,64,36] : profile == "aa" ? [110,90,32] : [122,70,38];
L=size[0]; W=size[1]; H=size[2]; R=6;
code = profile == "door" ? "DOOR" : profile == "sos" ? "SOS" : profile == "flood" ? "FLOOD" : profile == "smoke" ? "SMOKE I/O" : profile == "co" ? "CO I/O" : profile == "gas" ? "GAS I/O" : "AA POWER";
assert(wall>=2 && floor_t>=2 && lid_t>=2);
assert(board_w+12<W-2*wall);
module rounded(l,w,r,h) { linear_extrude(height=h) hull() for(x=[r,l-r],y=[r,w-r]) translate([x,y]) circle(r=r); }
module positions() { for(x=[7,L-7],y=[7,W-7]) translate([x,y,0]) children(); }
module ears() { for(x=[18,L-18]) translate([x,W-2,0]) hull(){ cylinder(d=12,h=floor_t); translate([0,9,0]) cylinder(d=12,h=floor_t); } }
module base() {
 difference(){
  union(){
   difference(){ rounded(L,W,R,H); translate([wall,wall,floor_t]) rounded(L-2*wall,W-2*wall,R-wall,H); }
   positions() translate([0,0,floor_t-0.1]) cylinder(d=9.6,h=H-floor_t+0.1);
   ears();
  }
  positions() translate([0,0,H-10]) cylinder(d=pilot,h=10.2);
  for(x=[18,L-18]) translate([x,W+7,-0.1]) cylinder(d=4.3,h=floor_t+0.2);
  // two straps: use insulating spacers beneath PCB, route ties away from antenna/components
  for(x=[22,46],y=[W/2-board_w/2-3,W/2+board_w/2+3]) translate([x-3,y-1.6,-0.1]) cube([6,3.2,floor_t+0.2]);
  // open-top notches: support-free, position to measured USB plug and cable
  translate([-0.1,W/2-usb_w/2,5]) cube([wall+0.2,usb_w,H]);
  if(profile!="sos") translate([L-25-cable_w/2,-0.1,8]) cube([cable_w,wall+0.2,H]);
 }
}
module engrave(t,x,y,s){ translate([x,W-y,-0.1]) mirror([0,1,0]) linear_extrude(height=0.65) text(t,size=s,halign="center",valign="center",font="Liberation Sans:style=Bold"); }
module lid(){
 difference(){
  rounded(L,W,R,lid_t);
  positions() translate([0,0,-0.1]) cylinder(d=clearance,h=lid_t+0.2);
  if(profile=="sos") translate([L-36,W/2,-0.1]) cylinder(d=button_d,h=lid_t+0.2);
  // ventilation for electronics only; no IP rating or sensing performance claimed
  if(profile!="sos" && profile!="aa") for(i=[0:4]) translate([L-26,15+i*5,-0.1]) cube([12,2,lid_t+0.2]);
  engrave("VedaSentio",profile=="sos"?35:L/2,12,5);
  engrave(code,profile=="sos"?35:L/2,22,4);
 }
}
module coupon(){ difference(){ cube([80,28,4]); for(i=[0:3]) translate([8+12*i,8,-0.1]) cylinder(d=2.5+0.2*i,h=4.2); translate([65,14,-0.1]) cylinder(d=button_d,h=4.2); } }
if(part=="base") base(); else if(part=="lid") lid(); else if(part=="coupon") coupon(); else assert(false,"Unknown part");
