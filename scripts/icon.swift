import AppKit
let size=NSSize(width:1024,height:1024)
let img=NSImage(size:size)
img.lockFocus()
let base=NSBezierPath(roundedRect:NSRect(x:64,y:64,width:896,height:896),xRadius:212,yRadius:212)
NSGradient(starting:NSColor(calibratedRed:0.06,green:0.15,blue:0.23,alpha:1),ending:NSColor(calibratedRed:0.12,green:0.49,blue:0.62,alpha:1))!.draw(in:base,angle:45)
NSColor.white.withAlphaComponent(0.94).setFill()
for (x,y,w,h) in [(228,270,130,310),(447,270,130,450),(666,270,130,190)]{
    NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:38,yRadius:38).fill()
}
NSColor(calibratedRed:0.42,green:0.96,blue:0.86,alpha:1).setFill()
let star=NSBezierPath()
star.move(to:NSPoint(x:726,y:805));star.line(to:NSPoint(x:758,y:727));star.line(to:NSPoint(x:836,y:695));star.line(to:NSPoint(x:758,y:663));star.line(to:NSPoint(x:726,y:585));star.line(to:NSPoint(x:694,y:663));star.line(to:NSPoint(x:616,y:695));star.line(to:NSPoint(x:694,y:727));star.close();star.fill()
img.unlockFocus()
let png=NSBitmapImageRep(data:img.tiffRepresentation!)!.representation(using:.png,properties:[:])!
try png.write(to:URL(fileURLWithPath:CommandLine.arguments[1]),options:.withoutOverwriting)
