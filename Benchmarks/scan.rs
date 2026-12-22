use std::{io::{self, Read},hint::black_box,time::Instant};
#[inline(never)]
fn scan(data:&[u8], separator:u8, out:&mut Vec<usize>) {
    out.clear();
    for (i,&byte) in data.iter().enumerate() {
        if byte == separator {out.push(i);}
    }
}
fn main(){
    let mut bytes=Vec::new();
    io::stdin().read_to_end(&mut bytes).unwrap();
    let sep=std::env::args().nth(1).unwrap().parse().unwrap();
    let mut out=Vec::new();
    for _ in 0..35 {
        let start=Instant::now();
        scan(black_box(&bytes), sep, &mut out);
        let elapsed=start.elapsed().as_nanos();
        println!("{} {} {}",elapsed,out.len(),out.iter().sum::<usize>());
    }
}
