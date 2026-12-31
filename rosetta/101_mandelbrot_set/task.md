# Mandelbrot set

Rosetta Code task: *Mandelbrot set* — generate and draw the Mandelbrot set.

Draw it as text, 72 columns by 28 rows. Each character cell stands for the
complex number c at the **centre** of the cell, over the region
real part -2.2 to 0.8 (left to right) and imaginary part 1.2 to -1.2 (top to
bottom): with cell width dx = 3.0 / 72 and height dy = 2.4 / 28, the first
column's centre is -2.2 + dx/2 and each column adds dx; the first row's centre
is 1.2 - dy/2 and each row subtracts dy.

For each c, iterate z = z² + c from z = 0 (in 64-bit floating point) and count
how many iterations k (0 to 59) pass before |z|² exceeds 4, checking before each
iteration; a point still bounded after 60 iterations is in the set.

Shade with the ten characters ` .:-=+*#%@` (the first is a space): a point in
the set gets `@`, and an escaping point gets the character at index
`k * 9 / 60` (integer division). Print each row as one line, trailing spaces
included.

## Output

```text
                                                                        
                                                ..                      
                                               ..:.-.                   
                                              ..::-:..                  
                                            ...@@@@@-:.                 
                                         ......@@@@@-...                
                                     ..-:..+@+@@@@@@@--#=....%.         
                                    ...@@@@@@@@@@@@@@@@@@@@@@::         
                                  ..+::@@@@@@@@@@@@@@@@@@@@#:..         
                     .:.............:@@@@@@@@@@@@@@@@@@@@@@@@:.-        
                     ...=:..-::....-@@@@@@@@@@@@@@@@@@@@@@@@@@:.        
                    ....-@@@@@@@=::@@@@@@@@@@@@@@@@@@@@@@@@@@@@+        
                 .....:@@@@@@@@@@@-@@@@@@@@@@@@@@@@@@@@@@@@@@@=         
         ..........:@@*@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@..         
         ..........:@@*@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@..         
                 .....:@@@@@@@@@@@-@@@@@@@@@@@@@@@@@@@@@@@@@@@=         
                    ....-@@@@@@@=::@@@@@@@@@@@@@@@@@@@@@@@@@@@@+        
                     ...=:..-::....-@@@@@@@@@@@@@@@@@@@@@@@@@@:.        
                     .:.............:@@@@@@@@@@@@@@@@@@@@@@@@:.-        
                                  ..+::@@@@@@@@@@@@@@@@@@@@#:..         
                                    ...@@@@@@@@@@@@@@@@@@@@@@::         
                                     ..-:..+@+@@@@@@@--#=....%.         
                                         ......@@@@@-...                
                                            ...@@@@@-:.                 
                                              ..::-:..                  
                                               ..:.-.                   
                                                ..                      
                                                                        
```
