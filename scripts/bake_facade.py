"""Author a detailed repeating curtain-wall atlas and a matched light mask.

The atlas stays tileable for the authored city meshes, but each bay has its own
glass tint, mullions, balcony depth and reflected-sky streaks so a whole block
does not read like one flat blue bitmap at race distance.
"""
from pathlib import Path
from PIL import Image, ImageDraw
import math
import random

out=Path(__file__).resolve().parents[1]/"NitroDrift/Assets.scnassets/City"
rng=random.Random(81013)
size=1024
im=Image.new("RGB",(size,size),(46,76,94))
night=Image.new("RGB",im.size,(0,0,0))
draw,glow=ImageDraw.Draw(im),ImageDraw.Draw(night)
bay_width=size/5
floor_height=size/4

for floor in range(4):
    y0=round(floor*floor_height)
    y1=round((floor+1)*floor_height)
    for bay in range(5):
        x0=round(bay*bay_width)
        x1=round((bay+1)*bay_width)
        tint=rng.randint(-13,14)
        base=(55+tint, 91+tint, 112+tint)
        # A cool vertical glass gradient with a soft reflected-sky band.
        for dy in range(y0+4,y1-4):
            progress=(dy-y0)/max(1,floor_height)
            reflection=round(17*math.sin(progress*math.pi))
            rgb=(max(0,base[0]+reflection), max(0,base[1]+reflection), max(0,base[2]+reflection))
            draw.line((x0+4,dy,x1-4,dy),fill=rgb)
        draw.rectangle((x0+7,y0+12,x1-8,y0+floor_height*0.42),
                       fill=(107+tint,137+tint,150+tint))
        # Desaturated sky reflections make the panels catch a highlight when
        # the camera sweeps past instead of appearing as flat painted boxes.
        for stripe in range(3):
            start=x0+12+stripe*round(bay_width/3.0)
            width=max(11,round(bay_width*0.085))
            draw.polygon([(start,y0+10),(start+width,y0+10),
                          (start+width-30,y1-16),(start-18,y1-16)],
                         fill=(144,175,184,))
        # Interior window grid with a varied warm/cool occupancy pattern.
        inner_left=x0+18
        inner_right=x1-18
        inner_top=y0+22
        inner_bottom=y1-26
        columns=4
        rows=4
        cell_w=(inner_right-inner_left)/columns
        cell_h=(inner_bottom-inner_top)/rows
        for row in range(rows):
            for column in range(columns):
                left=round(inner_left+column*cell_w+5)
                top=round(inner_top+row*cell_h+5)
                right=round(inner_left+(column+1)*cell_w-6)
                bottom=round(inner_top+(row+1)*cell_h-7)
                if rng.random()<0.35:
                    tone=rng.choice(((174,157,116),(121,157,169),(93,126,145)))
                    draw.rectangle((left,top,right,bottom),fill=tone)
                    draw.line((left+3,top+5,right-3,top+5),fill=tuple(max(0,c-18) for c in tone),width=2)
                else:
                    draw.rectangle((left,top,right,bottom),fill=(57+tint,91+tint,111+tint))
        # A few deep balconies and sunshades break up the repeated silhouette.
        if (floor+bay*2)%5 in (0,3):
            balcony_y=y0+round(floor_height*0.63)
            draw.rectangle((x0+11,balcony_y,x1-12,balcony_y+8),fill=(41,55,61))
            for rail in range(x0+18,x1-12,18):
                draw.line((rail,balcony_y+8,rail,balcony_y+31),fill=(158,169,170),width=2)
            draw.line((x0+16,balcony_y+31,x1-16,balcony_y+31),fill=(177,186,184),width=2)
        if (floor+bay)%4==1:
            awning_y=y0+round(floor_height*0.18)
            draw.rectangle((x0+17,awning_y,x1-17,awning_y+7),fill=(179,191,188))
            for slat in range(x0+20,x1-18,13):
                draw.line((slat,awning_y+8,slat-8,awning_y+24),fill=(99,120,126),width=2)
        # Structural mullions and floor slab edges.
        draw.rectangle((x0+2,y0+2,x0+7,y1-2),fill=(37,52,60))
        draw.line((x1-6,y0+3,x1-6,y1-3),fill=(176,192,194),width=2)
        draw.line((x0+8,y1-10,x1-8,y1-10),fill=(33,47,54),width=7)
        draw.line((x0+10,y1-5,x1-10,y1-5),fill=(137,155,157),width=2)
        # Matching emissive mask. Most windows remain dark so night blocks
        # have depth, with occasional offices and signage glowing through.
        for row in range(rows):
            for column in range(columns):
                if rng.random()<0.27:
                    left=round(inner_left+column*cell_w+7)
                    top=round(inner_top+row*cell_h+7)
                    right=round(inner_left+(column+1)*cell_w-8)
                    bottom=round(inner_top+(row+1)*cell_h-8)
                    glow.rectangle((left,top,right,bottom),fill=rng.choice(
                        ((200,166,103),(119,160,181),(219,187,124))))
        if (floor+bay)%6==0:
            glow.rectangle((x0+23,y0+32,x1-23,y0+54),fill=(217,170,94))

im.save(out/"facade-day.jpg",quality=96,subsampling=0)
night.save(out/"facade-lit.png",optimize=True)

# Matched micro-surface maps keep the window wall from reading as a flat
# painted atlas once the camera gets close to a tower. The normal map is
# derived from the authored luminance so mullions and recessed bays catch the
# daylight direction consistently with the colour map.
gray=im.convert("L")
normal=Image.new("RGB", im.size)
npix=normal.load(); gp=gray.load()
for y in range(size):
    for x in range(size):
        left=gp[max(0,x-1),y]; right=gp[min(size-1,x+1),y]
        up=gp[x,max(0,y-1)]; down=gp[x,min(size-1,y+1)]
        nx=max(-1,min(1,(right-left)/96.0))
        ny=max(-1,min(1,(down-up)/96.0))
        nz=1.0
        length=math.sqrt(nx*nx+ny*ny+nz*nz)
        npix[x,y]=(round((nx/length*0.5+0.5)*255),
                   round((ny/length*0.5+0.5)*255),
                   round((nz/length*0.5+0.5)*255))
normal.save(out/"facade-normal.png", optimize=True)
rough=gray.point(lambda value: max(44, min(210, 205-int(value*0.48))))
rough.save(out/"facade-roughness.png", optimize=True)
