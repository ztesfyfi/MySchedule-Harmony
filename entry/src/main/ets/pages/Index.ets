import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { DayOverride, ScheduleConfig, ScheduleDate, Shift } from '../model/ScheduleModel';
import { ScheduleStore } from '../service/ScheduleStore';

@Entry
@Component
struct Index {
  @State private month: Date = new Date();
  @State private selected: Date = new Date();
  @State private config: ScheduleConfig = new ScheduleConfig();
  @State private activeTab: number = 0;
  private context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
  private weekdays: string[] = ['日','一','二','三','四','五','六'];

  aboutToAppear(): void { this.restore(); }

  private async restore(): Promise<void> {
    this.config = await ScheduleStore.load(this.context);
  }

  private async save(): Promise<void> {
    await ScheduleStore.save(this.context,this.config);
  }

  private cloneConfig(): ScheduleConfig {
    const c=new ScheduleConfig();
    c.anchorDate=this.config.anchorDate;
    c.cycleShiftIds=[...this.config.cycleShiftIds];
    c.shifts=this.config.shifts.map((s: Shift)=>new Shift(s.id,s.name,s.startTime,s.endTime,s.color));
    c.overrides=this.config.overrides.map((o: DayOverride)=>new DayOverride(o.dateKey,o.shiftId));
    return c;
  }

  private dates(): (Date|null)[] {
    const first=new Date(this.month.getFullYear(),this.month.getMonth(),1);
    const total=new Date(this.month.getFullYear(),this.month.getMonth()+1,0).getDate();
    const list:(Date|null)[]=[];
    for(let i=0;i<first.getDay();i++) list.push(null);
    for(let d=1;d<=total;d++) list.push(new Date(this.month.getFullYear(),this.month.getMonth(),d));
    while(list.length%7!==0) list.push(null);
    return list;
  }

  private shift(date: Date): Shift { return ScheduleDate.shiftFor(date,this.config); }
  private selectedKey(): string { return ScheduleDate.key(this.selected); }
  private monthLabel(): string { return this.month.getFullYear()+'年'+(this.month.getMonth()+1)+'月'; }

  private async nextShift(): Promise<void> {
    const current=this.shift(this.selected);
    const idx=this.config.shifts.findIndex((s: Shift)=>s.id===current.id);
    const next=this.config.shifts[(idx+1)%this.config.shifts.length];
    const key=this.selectedKey();
    const found=this.config.overrides.find((o: DayOverride)=>o.dateKey===key);
    if(found) found.shiftId=next.id;
    else this.config.overrides.push(new DayOverride(key,next.id));
    this.config=this.cloneConfig();
    await this.save();
    promptAction.showToast({message:key+' 已单独调整为 '+next.name});
  }

  private count(shift: Shift): number {
    let n=0;
    const days=new Date(this.month.getFullYear(),this.month.getMonth()+1,0).getDate();
    for(let d=1;d<=days;d++){
      if(this.shift(new Date(this.month.getFullYear(),this.month.getMonth(),d)).id===shift.id) n++;
    }
    return n;
  }

  build() {
    Column() {
      Row() {
        Text('我的排班').fontSize(23).fontWeight(FontWeight.Bold).fontColor('#182230')
        Blank()
        Text('本地数据').fontSize(12).fontColor('#98A2B3')
      }.width('100%').padding({left:20,right:20,top:18,bottom:18})

      Row() {
        Text(this.monthLabel()).fontSize(20).fontWeight(FontWeight.Bold).fontColor('#182230')
        Blank()
        Button('‹').width(42).height(36).backgroundColor('#EDF2FA').fontColor('#344054')
          .onClick(()=>this.month=new Date(this.month.getFullYear(),this.month.getMonth()-1,1))
        Button('›').width(42).height(36).margin({left:8}).backgroundColor('#EDF2FA').fontColor('#344054')
          .onClick(()=>this.month=new Date(this.month.getFullYear(),this.month.getMonth()+1,1))
      }.width('100%').padding({left:20,right:20,bottom:14})

      GridRow({columns:7}) {
        ForEach(this.weekdays,(w:string)=>{
          GridCol(){ Text(w).width('100%').textAlign(TextAlign.Center).fontSize(12).fontColor('#98A2B3') }
        },(w:string)=>w)
      }.padding({left:10,right:10,bottom:8})

      GridRow({columns:7}) {
        ForEach(this.dates(),(d:Date|null,i:number)=>{
          GridCol() {
            if(d!==null) {
              Column({space:4}) {
                Text(d.getDate().toString()).width(34).height(34).textAlign(TextAlign.Center)
                  .fontSize(15).fontWeight(this.selectedKey()===ScheduleDate.key(d)?FontWeight.Bold:FontWeight.Medium)
                  .fontColor(this.selectedKey()===ScheduleDate.key(d)?'#FFFFFF':'#263445')
                  .borderRadius(18)
                  .backgroundColor(this.selectedKey()===ScheduleDate.key(d)?'#3478F6':Color.Transparent)
                Text(this.shift(d).name).fontSize(10).fontColor(this.shift(d).color).maxLines(1)
              }.width('100%').height(66).justifyContent(FlexAlign.Center)
                .onClick(()=>this.selected=d as Date)
            } else { Column().height(66) }
          }
        },(_:Date|null,i:number)=>i.toString())
      }.padding({left:10,right:10})

      Divider().color('#E9EDF3').margin({left:20,right:20,top:8,bottom:12})

      Column({space:12}) {
        Row() {
          Text(this.selectedKey()).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
          Blank()
          Text('单日调整不会改变后续循环').fontSize(10).fontColor('#98A2B3')
        }
        Row() {
          Column({space:3}) {
            Text(this.shift(this.selected).name).fontSize(19).fontWeight(FontWeight.Bold)
              .fontColor(this.shift(this.selected).color)
            Text(this.shift(this.selected).startTime.length>0?
              this.shift(this.selected).startTime+' - '+this.shift(this.selected).endTime:'休息日')
              .fontSize(12).fontColor('#667085')
          }
          Blank()
          Button('调整当天').backgroundColor('#3478F6').fontColor('#FFFFFF')
            .onClick(()=>this.nextShift())
        }
      }.padding(16).backgroundColor('#FFFFFF').borderRadius(16)
        .margin({left:16,right:16,top:4,bottom:16})

      Column({space:10}) {
        Text('本月统计').fontSize(16).fontWeight(FontWeight.Bold).fontColor('#182230')
        Row({space:8}) {
          ForEach(this.config.shifts,(s:Shift)=>{
            Column({space:5}) {
              Text(s.name).fontSize(12).fontColor('#667085')
              Text(this.count(s)+' 天').fontSize(20).fontWeight(FontWeight.Bold).fontColor(s.color)
            }.layoutWeight(1).padding(12).backgroundColor('#FFFFFF').borderRadius(12)
          },(s:Shift)=>s.id)
        }
      }.padding({left:16,right:16})

      Blank()
      Row() {
        this.nav('排班',0,'▦')
        this.nav('班次',1,'◷')
        this.nav('提醒',2,'♧')
        this.nav('统计',3,'▥')
        this.nav('我的',4,'●')
      }.height(60).backgroundColor('#FFFFFF')
        .border({width:{top:1},color:'#EEF1F5'})
    }.width('100%').height('100%').backgroundColor('#F5F7FA')
  }

  @Builder
  private nav(label:string,index:number,symbol:string) {
    Column({space:4}) {
      Text(symbol).fontSize(18).fontColor(this.activeTab===index?'#3478F6':'#98A2B3')
      Text(label).fontSize(10).fontColor(this.activeTab===index?'#3478F6':'#98A2B3')
    }.layoutWeight(1).height('100%').justifyContent(FlexAlign.Center)
      .onClick(()=>{
        this.activeTab=index;
        if(index!==0) promptAction.showToast({message:label+'页面正在开发'});
      })
  }
}
